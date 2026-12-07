# nix-on-droid 上的定时任务：supercronic（单个静态 Go 二进制、不需要 root、
# 不依赖 /etc/passwd）+ dinit 托管（modules/features/dinit.nix）。
#
# 服务描述、crontab、任务列表（`cron.jobs`）全部是 Home Manager 的（本文件的
# `homeModules.cron`）；droid 层（`droidModules.cron`）只负责把它挂到主用户的 HM
# 上。droid 机器/模块这样声明任务：
#
#   hm.cron.jobs.pull-deploy = {
#     schedule = "17 */6 * * *";
#     command = "${...}/bin/pull-deploy";
#   };
#
# jobs 非空才会起服务（没有「开了但没任务」的状态）。时区跟随
# modules/common/droid.nix 的 time.timeZone。
#
# ── crontab 走跨代际稳定的 home 路径 ────────────────────────────────────────
#
# supercronic 读的 crontab 必须「路径本身不变、内容随代际换向」：
#
#   $XDG_CONFIG_HOME/supercronic-crontab -> /nix/store/…
#
# 服务描述（store 里的 cron-run 脚本）里只有这个路径，所以描述跨 generation
# 完全不变（hash 不变 → dinit 不会重启它）。内容更新由 HM 的 linkGeneration
# 原子换 symlink 完成，重读交给 supercronic 自己：
#
#   dinitctl signal USR2 cron
#
# 这条命令由 `dinit.afterApply` 在每次应用后发出（描述没变，HM 的 dinit 后端不会
# 主动碰这个服务）。
#
# supercronic 收到 SIGUSR2 只停止「调度」，然后等正在跑的任务结束后才重读 crontab；
# 它不会给任务发信号（和 SIGTERM 的 shutdown 不同）。所以从 pull-deploy 任务内部
# 触发的 reload 不会杀死 pull-deploy 自己。
#
# 几个不能踩的坑：
#   - 不能用 HUP：supercronic 只 Notify 了 INT/TERM/QUIT/USR2，SIGHUP 走默认
#     动作＝直接终止进程。
#   - `-inotify` 在这里没用：HM 只换 symlink，解析后的 store inode 不变，收不到
#     任何事件（实测）。
{ self, ... }:
let
  homeModule =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.cron;

      commandOf = c: if lib.isString c then c else lib.getExe c;

      crontabRaw = pkgs.writeText "nix-on-droid-crontab.in" (
        lib.concatStringsSep "" (
          lib.mapAttrsToList (name: job: ''
            # ${name}
            ${job.schedule} ${commandOf job.command}
          '') cfg.jobs
        )
      );

      # HM 的 home-files 路径：跨 generation 不变，内容随代际换向。
      crontabPath = "${config.xdg.configHome}/supercronic-crontab";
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
        # 构建期用 `supercronic -test` 校验：某个 schedule 写错时 build 就失败，
        # 而不是等到 reload 时 supercronic Fatal 退出、被 dinit 反复重启（服务整个
        # 挂掉，且下一次 reload 也不会成功）。
        xdg.configFile."supercronic-crontab".source = pkgs.runCommand "nix-on-droid-crontab" { } ''
          ${lib.getExe pkgs.supercronic} -test ${crontabRaw}
          cp ${crontabRaw} $out
        '';

        dinit = {
          services.cron = {
            command = pkgs.writeScriptBin "cron-run" ''
              #!${pkgs.runtimeShell}
              exec ${lib.getExe pkgs.supercronic} -passthrough-logs ${crontabPath}
            '';
            # 崩溃后一直拉回来（dinit 默认 10 秒内 3 次就放弃）。
            restart-limit-count = 0;
            restart-delay = 1;
            # 任务输出要留在盘上（部署失败时唯一的现场），所以落文件。dinit 不轮转，
            # 日志和 dinit.log 同目录（$XDG_STATE_HOME/dinit/cron.log），需要时自己清。
            log-type = "file";
            logfile = "${config.xdg.stateHome}/dinit/cron.log";
          };

          # crontab 的 symlink 由 HM 的 linkGeneration 换好；服务描述没变，所以要
          # 在应用之后显式让 supercronic 重读 crontab。放在 dinit.afterApply 里：
          # 此时实例一定在跑（HM 的 dinit 后端已经导出 socket 路径）。
          afterApply = ''
            ${lib.getExe' config.dinit.package "dinitctl"} signal USR2 cron > /dev/null 2>&1 || true
          '';
        };
      };
    };
in
{
  # Home Manager 入口：任务选项 + crontab + dinit 服务描述。
  flake.homeModules.cron = homeModule;

  # droid 侧入口：只把 home 模块挂到主用户的 HM 上（`hm` 别名见
  # modules/home/home.nix），任务由消费方写 `hm.cron.jobs.*`。
  flake.droidModules.cron = {
    hm.imports = [ self.homeModules.cron ];
  };
}
