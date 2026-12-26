# 拉取式自动部署（客户端）：非局域网机器自己定时检查并切换。
#
# 服务端见 modules/ci.nix 的 mkPull：main push 之后 nixbot 会把每台机器的目标
# toplevel 写成纯文本文件 https://cache.lubui.com:8443/desired-state/<机器名>
# （内容就是 store path）。这里的三台机器各自按周期：
#
#   1. 拉自己那个文件（拿不到就当没事发生，下个周期再试）；
#   2. 和「当前 system」比较 —— 只是 readlink -f 一个固定的 profile/gcroot 链接；
#   3. 不一致就 `nix build --no-link <outPath>` 拉闭包（并行替代），再用该
#      generation 自带的命令激活。
#
# 全程不做 nix 求值、不碰 git，也不需要 JSON 解析：机器只需要能访问
# cache.lubui.com。
#
# 为什么用 `nix build <store path>` 而不是 `nix copy --from`：
#   · 它走的是 substitution goal，按 `max-substitution-jobs`（默认 16）并行拉 NAR，
#     而 `nix copy` 是逐 path 串行拷；
#   · 显式给 store path 时不受派生的 `allowSubstitutes = false` 影响（这一点实测过：
#     带 allowSubstitutes/preferLocalBuild 的派生，删掉后仍能从 file:// 缓存被
#     `nix build` 替代回来），所以 NixOS / system-manager / nix-on-droid 这些把
#     toplevel 标成 allowSubstitutes = false 的目标也照样能拉；
#   · 缓存里万一真的没有，它会退化成在本地构建，而不是直接失败。
# darwin 多一个 `--profile`：拉下来的同时把它登记成当前 profile。
#
# ── 手动触发 / 预演 ─────────────────────────────────────────────────────────
#
# 三个 class 都把脚本装进了 system profile，所以命令本身在 PATH 里：
#
#   pull-deploy --dry    预演：拉清单，和当前 system 比较；不一致就
#                        `nix store diff-closures <当前> <清单>` 打印这次会变动的包，
#                        不激活、不写 profile/gcroot。不需要 root（只是下载 + 只读）。
#                        注意它会先把清单里的闭包拉下来 —— 差异必须两边都在 store 里
#                        才算得出来；拉下来不激活，系统状态不变，反而让随后的真部署更快。
#   pull-deploy          立刻真部署一次（需要 root：activate 要写 /etc、gcroots、profile）
#
# 也可以走各自的调度器（保证不和正在跑的那一次并发）：
#
#   work-macbook   sudo launchctl kickstart -k system/pull-deploy
#                  激活过程没有终端输出，日志在 /var/log/pull-deploy.log
#   devbox         sudo systemctl start pull-deploy
#                  journalctl -u pull-deploy -f 看输出
#   nix-on-droid   supercronic 没有「现在就跑一次」的入口，只能直接跑脚本
#
# systemd / launchd 手动触发和定时触发天然互斥（同一个 unit / job 不会并发）；
# droid 直接跑脚本时靠脚本自带的 flock 和 cron 任务互斥。
#
# 三台的脚本本身是幂等的：清单和当前 system 一致时什么都不做，所以重复触发无副作用。
let
  # 三个 class 共用的选项。机器名显式写（devbox / work-macbook / nix-on-droid），
  # 不猜 hostname：清单的 key 就是它。
  commonOptions =
    { lib, config, ... }:
    {
      options.pullDeploy = {
        enable = lib.mkEnableOption "由 CI 发布的 desired-state 清单驱动的拉取式部署";

        machine = lib.mkOption {
          type = lib.types.str;
          description = "机器名：既是 modules/ci.nix 里 mkPull 的第一个参数，也是清单文件名。";
        };

        stateUrl = lib.mkOption {
          type = lib.types.str;
          default = "${config.pullDeploy.cacheUrl}/desired-state/${config.pullDeploy.machine}";
          defaultText = lib.literalExpression ''"''${config.pullDeploy.cacheUrl}/desired-state/''${config.pullDeploy.machine}"'';
          description = "该机器的期望 toplevel 地址（纯文本 store path）。";
        };

        cacheUrl = lib.mkOption {
          type = lib.types.str;
          default = "https://cache.lubui.com:8443";
          description = ''
            home-server 上的缓存/文件服务（harmonia + desired-state）。
            `stateUrl` 默认由它拼出，同时也当 `nix build` 的 substituter 前缀用。
          '';
        };

        onCalendar = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          example = "*-*-* 06:00:00";
          description = ''
            systemd `OnCalendar` 表达式（按本机时区，例如 `*-*-* 06:00:00` = 每天
            本地 06:00）。设了就用它触发（`Persistent = true`：错过的那次开机后补），
            不再用 `intervalMinutes`。只对 system-manager（devbox）的 timer 生效。
          '';
        };
      };
    };

  # 三个 class 共用的脚本；deployShell 是各平台「拿 outPath 激活」的那几行。
  #
  # 脚本无状态：比较结果是当前 system 的纯函数，部署本身幂等，失败就等下一个
  # 周期（防重复靠调度器自己：systemd 同一个 oneshot 不会并发启动，launchd 同一个
  # job 也不会，只有 cron 需要显式加锁）。所以只有 droid 传 lock。
  mkPullDeploy =
    {
      pkgs,
      machine,
      stateUrl,
      current,
      lock ? null,
      extraInputs ? [ ],
      deployShell,
    }:
    let
      inherit (pkgs) lib;

      # supercronic 是 cron 语义，可能在上一次还没跑完时再起一个，所以只有它需要锁。
      # 用 flock 而不是自己维护状态文件：进程一死锁自动释放。
      lockSetup = lib.optionalString (lock != null) ''
        mkdir -p "$(dirname '${lock}')"
        exec 9>'${lock}'
        if ! flock -n 9; then
          echo "上一次 pull-deploy 还在跑，跳过这一轮"
          exit 0
        fi
      '';
    in
    pkgs.writeShellApplication {
      name = "pull-deploy";
      runtimeInputs = [
        pkgs.curl
        pkgs.coreutils
        pkgs.nix
      ]
      ++ extraInputs;
      text = ''
        state_url='${stateUrl}'
        current='${current}'

        # 唯一的参数是 --dry：只打印差异，不做任何会改变系统状态的事。
        # --dry-run / -n 是别名，方便手滑。
        dry_run=false
        if [ "$#" -gt 1 ]; then
          echo "用法: pull-deploy [--dry]" >&2
          exit 2
        fi
        case "''${1:-}" in
          -n | --dry | --dry-run) dry_run=true ;;
          "") ;;
          -h | --help)
            echo "用法: pull-deploy [--dry]"
            echo
            echo "  不加参数   立即按清单切换（需要 root）"
            echo "  --dry      只打印与清单的闭包差异，不激活"
            exit 0
            ;;
          *)
            echo "用法: pull-deploy [--dry]" >&2
            exit 2
            ;;
        esac

        ${lockSetup}

        if ! want=$(curl -fsSL --retry 2 "$state_url"); then
          echo "取不到 $state_url，保持现状" >&2
          exit 0
        fi

        # 文件里只有一个 store path（可能带结尾换行，命令替换已剥掉）。
        case "$want" in
          /nix/store/*) ;;
          *)
            echo "$state_url 的内容不像 store path：$want" >&2
            exit 0
            ;;
        esac

        have=$(readlink -f "$current" 2>/dev/null || true)
        if [ "$want" = "$have" ]; then
          # 正常定时运行时保持安静（否则每半小时往 journal 写一行噪音）；
          # 手动 --dry 时给个人能看懂的结论。
          if [ "$dry_run" = true ]; then
            echo "==> ${machine}: 已经是最新的 $want，没有待应用的变更"
          fi
          exit 0
        fi

        if [ "$dry_run" = true ]; then
          echo "==> ${machine}: $have -> $want"
          echo "    （dry run：只比较闭包，不激活、不写 profile/gcroot）"
          if [ -n "$have" ] && [ -e "$have" ]; then
            # 两边闭包都得在 store 里才算得出差异，want 还没下载时这里会先替代下来。
            # 参数顺序是「旧的 新的」：`∅ → x` 是这次新装的，`x → ∅` 是这次去掉的，
            # `1.2 → 1.3` 是升/降级，行尾是闭包大小变化。
            nix store diff-closures "$have" "$want" ||
              echo "无法计算闭包差异：旧 generation 可能已被 GC，或缓存里没有 $want" >&2
          else
            echo "当前没有可比较的 generation（$current 未指向任何路径）" >&2
          fi
          exit 0
        fi

        echo "==> ${machine}: $have -> $want"
        ${deployShell}

        after=$(readlink -f "$current" 2>/dev/null || true)
        if [ "$after" != "$want" ]; then
          echo "激活后 $current 指向 $after，与清单的 $want 不一致" >&2
          exit 1
        fi
        echo "==> ${machine}: 已切换到 $want"
      '';
    };
in
{
  # ── nix-darwin（work-macbook）────────────────────────────────────────
  #
  # 用 LaunchDaemon 而不是 user agent：nix build --profile 和 activate 都要 root。
  # 后台激活会重启部分 launchd 服务，属预期行为。
  flake.darwinModules.pull-deploy =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.pullDeploy;

      pullDeploy = mkPullDeploy {
        inherit pkgs;
        inherit (cfg) machine stateUrl;
        current = "/run/current-system";
        deployShell = ''
          # toplevel 是可替代的：顺便用 --profile 把它登记成当前 profile。
          nix build --no-link --profile '${config.system.profile}' "$want"
          # activate 自己会更新 /run/current-system 和
          # /nix/var/nix/gcroots/current-system，不用等 activate-system。
          # 这个版本的 activate-user 已标 deprecated，root 直接跑不需要 SUDO_USER。
          "$want/sw/bin/darwin-rebuild" activate
        '';
      };
    in
    {
      imports = [ commonOptions ];

      options.pullDeploy.interval = lib.mkOption {
        type = lib.types.ints.positive;
        default = 3600 * 24;
        description = "检查间隔（秒，launchd StartInterval）。";
      };

      config = lib.mkIf cfg.enable {
        # 装进 system profile，这样 `pull-deploy --dry` 手动预演时不用去 store 里翻路径；
        # 定时切换仍然走下面的 LaunchDaemon（同一个 store path）。
        environment.systemPackages = [ pullDeploy ];

        # launchd 不会同时跑同一个 job 的两个实例，所以不需要 flock。
        launchd.daemons.pull-deploy = {
          serviceConfig = {
            ProgramArguments = [ "${pullDeploy}/bin/pull-deploy" ];
            StartInterval = cfg.interval;
            RunAtLoad = true;
            EnvironmentVariables = {
              HOME = "/var/root";
              PATH = "/nix/var/nix/profiles/system/sw/bin:/usr/bin:/bin:/usr/sbin:/sbin";
            };
            StandardOutPath = "/var/log/pull-deploy.log";
            StandardErrorPath = "/var/log/pull-deploy.log";
          };
        };
      };
    };

  # ── system-manager（devbox）──────────────────────────────────────────
  flake.sysModules.pull-deploy =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.pullDeploy;

      pullDeploy = mkPullDeploy {
        inherit pkgs;
        inherit (cfg) machine stateUrl;
        current = "/nix/var/nix/gcroots/system-manager-current";
        deployShell = ''
          nix build --no-link "$want"
          # 宿主工具必须优先：system-manager 的激活流程会从 PATH 调
          # systemd-tmpfiles，而 nixpkgs 的 systemd 262 在 devbox 的 5.4 内核上会
          # 报 EUNATCH（Protocol driver not attached）；宿主自带的 systemd 252 正常。
          # 同时 pre-activation assertion 也需要宿主的 /usr/bin/sudo。
          export PATH="/usr/bin:/bin:$PATH"
          # 先 activate 再 register：register 会把 gcroot/system-manager-current
          # 指到新 generation，而 pull-deploy 用这个链接判断「是否已部署」。若先
          # register 后 activate 失败，下次比较会误以为已经切换完成而不再重试。
          # activate 本身幂等，register 失败的话下一轮重跑也没问题。
          "$want/bin/system-manager-engine" activate --store-path "$want"
          # register 内部裸调 nix-env，所以上面的 runtimeInputs 必须带 nix。
          "$want/bin/system-manager-engine" register --store-path "$want"
        '';
      };
    in
    {
      imports = [ commonOptions ];

      options.pullDeploy.intervalMinutes = lib.mkOption {
        type = lib.types.ints.positive;
        default = 30;
        description = "检查间隔（分钟，systemd OnUnitActiveSec）。";
      };

      config = lib.mkIf cfg.enable {
        # 装进 system profile（落到 /run/system-manager/sw/bin），方便手动
        # `pull-deploy --dry` 预演；定时切换仍然走下面的 unit。
        environment.systemPackages = [ pullDeploy ];

        # systemd 对已经在跑的 oneshot 再触发 start 是 no-op，不会并发，不需要锁。
        systemd.services.pull-deploy = {
          script = "${pullDeploy}/bin/pull-deploy";
          # 激活过程会重写 /etc/systemd/system/pull-deploy.service。默认情况下
          # system-manager 会重启内容变化的 unit，从而把正在执行激活的 pull-deploy
          # 自己 TERM 掉，激活中途夭折。这里不跟随重启；新 unit 文件已经生效，
          # 下一个 timer 周期就会用新脚本。
          restartIfChanged = false;
          serviceConfig = {
            Type = "oneshot";
            User = "root";
          };
        };

        systemd.timers.pull-deploy = {
          wantedBy = [ "timers.target" ];
          timerConfig =
            if cfg.onCalendar != null then
              {
                OnCalendar = cfg.onCalendar;
                # 到点时机器没开着的话，开机后补跑一次
                Persistent = true;
              }
            else
              {
                OnBootSec = "10min";
                OnUnitActiveSec = "${toString cfg.intervalMinutes}min";
                RandomizedDelaySec = "5min";
              };
        };
      };
    };

  # ── nix-on-droid ─────────────────────────────────────────────────────
  #
  # 任务本身交给 modules/features/cron.nix（supercronic + dinit，服务描述在 HM），
  # 这里只声明一个 cron job。注意会话必须在（app 开着 + termux-wake-lock），新的
  # activation 也要下一个 session 才完全生效。
  flake.droidModules.pull-deploy =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.pullDeploy;

      pullDeploy = mkPullDeploy {
        inherit pkgs;
        inherit (cfg) machine stateUrl;
        current = "/nix/var/nix/profiles/nix-on-droid";
        # cron 语义可能重入；flock 在 util-linux 里（Android 也是 Linux）。
        lock = "${config.user.home}/.local/state/pull-deploy.lock";
        extraInputs = [ pkgs.util-linux ];
        deployShell = ''
          # 拉闭包（并行替代；activationPackage 的 allowSubstitutes = false
          # 只影响「经由派生去构建」的路径，不影响显式 store path）。
          nix build --no-link "$want"
          # activate 自己会 nix-env --profile /nix/var/nix/profiles/nix-on-droid --set。
          "$want/activate"
          # 这里不需要（也不该）重启 cron：crontab 走稳定的 home 路径，HM 的 dinit
          # 后端应用完改动后会 `dinitctl signal USR2 cron` 让 supercronic 重读；USR2
          # 只停调度、等本任务结束后才重读，不会杀掉正在跑这次激活的
          # pull-deploy。详见 modules/features/cron.nix 顶部注释。
        '';
      };
    in
    {
      # 不再显式 import cron 的模块：它和 droidModules.full 一起导入（
      # modules/features/cron.nix），重复 import 会报「option 已经声明过」。
      imports = [ commonOptions ];

      options.pullDeploy.schedule = lib.mkOption {
        type = lib.types.str;
        default = "17 */6 * * *";
        description = "cron 表达式（Home Manager 的 cron.jobs，见 modules/features/cron.nix）。";
      };

      config = lib.mkIf cfg.enable {
        # 任务列表是 Home Manager 的选项（modules/features/cron.nix），通过 `hm`
        # 别名（modules/home/home.nix）写进主用户的 HM。
        hm.cron.jobs.pull-deploy = {
          schedule = cfg.schedule;
          command = "${pullDeploy}/bin/pull-deploy";
        };

        # supercronic 只能等 cron 表达式到点，没有「立刻跑一次」的入口，所以把
        # 同一个脚本也放进 PATH，方便手动触发：`pull-deploy` / `pull-deploy --dry`。
        environment.packages = [ pullDeploy ];
      };
    };
}
