# nix-on-droid 上的定时任务：supercronic（单个静态 Go 二进制、不需要 root、
# 不依赖 /etc/passwd）+ dinit 托管（modules/options/droid-dinit.nix）。
#
# 为什么不用 systemd/launchd：Android 上没有。为什么不用 sleep 循环：后面还会加
# 别的任务，cron 表达式更省事，日志也统一在 dinit 的 logDir 里。
#
# 用法（机器侧）：
#   cron.jobs.pull-deploy = {
#     schedule = "17 */6 * * *";
#     command = "${...}/bin/pull-deploy";
#   };
#
# jobs 非空才会起服务（没有「开了但没任务」的状态）。时区跟随
# modules/common/droid.nix 的 time.timeZone。
#
# ── 为什么 crontab 走 /etc 而不是 store 路径 ────────────────────────────────
#
# 以前 cron-run 里写的是 supercronic 的 crontab store path（pkgs.writeText 的
# 产物），每代 generation 都不同，所以每次 activation 之后都得重启 cron 才能换上
# 新配置；而重启会 TERM 掉 supercronic（连带影响正在跑的任务），于是 pull-deploy
# 里只好塞一段「延后 5 秒、setsid 到新 session 去重启」的自我保护。
#
# 现在 crontab 放在稳定的 /etc 路径上：
#
#   /etc/supercronic-crontab -> /etc/static/supercronic-crontab -> /nix/store/…
#
# activation 只把 /etc/static 原子换向（见 nix-on-droid 的 setup-etc.sh），
# /etc/supercronic-crontab 这个路径本身不变，于是 cron 的服务描述跨 generation
# 完全不变（hash 不变 → dinit 不会重启它），配置更新交给 supercronic 自己 reload：
#
#   dinitctl signal USR2 cron
#
# 这条命令由 dinit.afterApply 在每次应用后发出（droid-dinit 的 dinit-start 末尾），
# 所以不需要自己算「crontab 有没有变」。
#
# supercronic 收到 SIGUSR2 只停止「调度」，然后等正在跑的任务结束后才重读 crontab；
# 它不会给任务发信号（和 SIGTERM 的 shutdown 不同）。所以从 pull-deploy 任务内部
# 触发的 reload 不会杀死 pull-deploy 自己。
#
# 几个不能踩的坑：
#   - 不能用 HUP：supercronic 只 Notify 了 INT/TERM/QUIT/USR2，SIGHUP 走默认
#     动作＝直接终止进程。
#   - `-inotify` 在这里没用：它 watch 的是解析后的 store inode，而 nix-on-droid 只
#     换 /etc/static 的指向，那个 inode 不变，收不到任何事件（实测）。
{ ... }:
{
  flake.droidModules.common =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.cron;

      commandOf = c: if lib.isString c then c else lib.getExe c;

      crontabName = "supercronic-crontab";
      crontabPath = "/etc/${crontabName}";

      crontabText = lib.concatStringsSep "" (
        lib.mapAttrsToList (name: job: ''
          # ${name}
          ${job.schedule} ${commandOf job.command}
        '') cfg.jobs
      );

      crontabRaw = pkgs.writeText "nix-on-droid-crontab.in" crontabText;

      # 构建期用 `supercronic -test` 校验：某个 schedule 写错时 build 就失败，
      # 而不是等到 reload 时 supercronic Fatal 退出、被 runsv 反复重启（服务整个
      # 挂掉，且下一次 reload 也不会成功）。
      #
      # 用 runCommand 而不是 runCommandLocal：这是 **aarch64-linux** 的 drv，在 x86 上
      # 求值/构建时 runLocal 的 preferLocalBuild 会先尝试本地 —— 把 aarch64 注册进
      # extra-platforms（binfmt）的机器会先把整个 aarch64 supercronic 闭包拉下来用
      # qemu 跑一遍，而 allowSubstitutes = false 又让这个文件永远进不了 cache。
      # 同 modules/wrappers/neovim/checks.nix、modules/features/mitmproxy。
      crontabFile = pkgs.runCommand "nix-on-droid-crontab" { } ''
        ${lib.getExe pkgs.supercronic} -test ${crontabRaw}
        cp ${crontabRaw} $out
      '';

      cronRun = pkgs.writeScriptBin "cron-run" ''
        #!${pkgs.runtimeShell}
        exec ${lib.getExe pkgs.supercronic} -passthrough-logs ${crontabPath}
      '';
    in
    {
      options.cron.jobs = lib.mkOption {
        default = { };
        description = "定时任务：名字 → { schedule = cron 表达式；command = 要执行的命令 }。";
        type = lib.types.attrsOf (
          lib.types.submodule {
            options = {
              schedule = lib.mkOption {
                type = lib.types.str;
                example = "17 */6 * * *";
                description = "标准 5 段 cron 表达式（分 时 日 月 周）。";
              };

              command = lib.mkOption {
                type = lib.types.either lib.types.str lib.types.package;
                description = "要执行的命令（字符串按原样写进 crontab，包则取 mainProgram）。";
              };
            };
          }
        );
      };

      config = lib.mkIf (cfg.jobs != { }) {
        # /etc/<name> 是稳定路径，内容随 generation 原子换向。
        environment.etc.${crontabName}.source = crontabFile;

        home-manager.config.dinit.services.cron = {
          command = cronRun;
          # 崩溃后一直拉回来（dinit 默认 10 秒内 3 次就放弃）。
          restart-limit-count = 0;
          restart-delay = 1;
          # 任务输出要留在盘上（部署失败时唯一的现场），所以落文件。dinit 不轮转，
          # 日志在 dinit.logDir/cron.log，需要时自己清。
          log-type = "file";
          logfile = "${config.dinit.logDir}/cron.log";
        };

        # crontab 是先换 /etc/static（activation 阶段的 setUpEtc）再由 dinit-start
        # （activationAfter）统一应用描述；描述没变，所以要在应用之后显式让
        # supercronic 重读 crontab。放在 dinit.afterApply 里：此时实例一定在跑。
        home-manager.config.dinit.afterApply = ''
          ${lib.getExe' config.dinit.package "dinitctl"} signal USR2 cron > /dev/null 2>&1 || true
        '';
      };
    };
}
