# nix-on-droid 上的服务管理器：只负责一个用户态 dinit 实例。
#
# 取代原来的 modules/options/droid-runit.nix。
#
# **服务描述不在这里。** 描述、启用集（boot 的 waits-for.d）、switch 时的
# reload/restart/stop 全部由 Home Manager 的 modules/features/dinit.nix 负责，
# 写到 `$XDG_CONFIG_HOME/dinit.d`（稳定的 home 路径，按代际切换）。本模块只做
# 三件事：
#   1. 把 dinit 装进 profile，固定并导出 socket 路径；
#   2. 在 activation 末尾和每次登录时把实例拉起来（幂等）；
#   3. 提供一个手动收工的 dinit-stop。
#
# 顺序：`startDinit` 这个 key 排在 `homeManager` 后面，所以开跑时 Home Manager 的
# activation 已经把 `~/.config/dinit.d` 换成本代的文件了（HM 自己的 dinitApply
# 更早跑过：实例没起时它会跳过，起来后 boot 直接读的就是新描述）。
#
# 为什么不再像 runit 那套写 /etc：不需要。dinit 的 `-d` 目录在启动时固定，而 HM
# 的 `~/.config/dinit.d` 是每代就地换 symlink 的稳定路径，reload 就能换新内容；
# 少一套 /etc 换向 + hash 记录 + 第二份渲染逻辑。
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
      cfg = config.dinit;

      # 固定在 home 下：XDG_RUNTIME_DIR 在 Android 会话里不一定有，两个会话拿到
      # 不同 socket 路径的话 dinitctl 会找不到实例。同时导出给 shell 用。
      socketPath = "${config.user.home}/.dinitctl";

      dinitStart = pkgs.writeShellApplication {
        name = "dinit-start";
        runtimeInputs = [
          cfg.package
          pkgs.coreutils
          pkgs.util-linux
        ];
        text = ''
          export DINIT_SOCKET_PATH=${lib.escapeShellArg socketPath}

          stateDir=${lib.escapeShellArg cfg.logDir}
          mkdir --parents "$stateDir"

          if dinitctl list > /dev/null 2>&1; then
            exit 0
          fi

          echo "dinit-start: 启动用户 dinit 实例（socket $DINIT_SOCKET_PATH）" >&2

          # stdin/stdout/stderr 必须脱离调用者：activation 的输出可能被管道读着，
          # dinit 一旦继承这个管道就永远不关，父进程会一直等 EOF。
          # dinit 自己的消息进 --log-file，服务输出走各自的 log-type。
          ${lib.getExe' pkgs.util-linux "setsid"} --fork ${lib.getExe' cfg.package "dinit"} --user \
            --services-dir ${lib.escapeShellArg "${config.home-manager.config.xdg.configHome}/dinit.d"} \
            --socket-path "$DINIT_SOCKET_PATH" \
            --log-file "$stateDir/dinit.log" \
            < /dev/null > /dev/null 2>&1 || true

          for _ in $(seq 1 50); do
            dinitctl list > /dev/null 2>&1 && exit 0
            sleep 0.1
          done

          echo "dinit-start: 实例没起来，见 $stateDir/dinit.log" >&2
        '';
      };

      dinitStop = pkgs.writeShellApplication {
        name = "dinit-stop";
        runtimeInputs = [
          cfg.package
          pkgs.coreutils
        ];
        text = ''
          export DINIT_SOCKET_PATH=${lib.escapeShellArg socketPath}
          if dinitctl list > /dev/null 2>&1; then
            echo "dinit-stop: 停止所有服务并退出 dinit" >&2
            dinitctl shutdown || true
          fi
        '';
      };
    in
    {
      options.dinit = {
        enable = lib.mkEnableOption "一个用户态的 dinit 实例来托管 Home Manager 的服务";

        package = lib.mkOption {
          type = lib.types.package;
          default = pkgs.dinit;
          defaultText = lib.literalExpression "pkgs.dinit";
          description = "提供 dinit / dinitctl 的包。";
        };

        logDir = lib.mkOption {
          type = lib.types.str;
          default = "${config.user.home}/.local/state/dinit";
          description = ''
            实例自身的状态目录（`dinit.log`）。服务自己的 `logfile` 放哪由
            {option}`home-manager.config.dinit.services` 的声明决定，通常也用这里。
          '';
        };
      };

      config = lib.mkIf cfg.enable {
        assertions = [
          {
            assertion = lib.meta.availableOn pkgs.stdenv.hostPlatform cfg.package;
            message = "dinit: ${cfg.package.name} 在 ${pkgs.stdenv.hostPlatform.system} 上不可构建。";
          }
          {
            assertion = config.home-manager.config != null;
            message = "dinit: 需要 Home Manager —— 服务描述由 modules/features/dinit.nix 写。";
          }
        ];

        environment.packages = [
          cfg.package
          dinitStart
          dinitStop
        ];

        # 让用户 shell 里的 dinitctl 直接找到实例。
        environment.sessionVariables.DINIT_SOCKET_PATH = socketPath;

        # Home Manager 的 dinit 后端：描述写 ~/.config/dinit.d，socket 用同一个。
        home-manager.config.dinit = {
          enable = true;
          inherit (cfg) package;
          socketPath = socketPath;
        };

        build.activationBefore.dinitStateDir = ''
          $DRY_RUN_CMD mkdir -p ${lib.escapeShellArg cfg.logDir}
        '';

        # key 排在 `homeManager` 之后：开跑时 ~/.config/dinit.d 已经是本代的文件。
        build.activationAfter.startDinit = ''
          $DRY_RUN_CMD ${dinitStart}/bin/dinit-start
        '';

        # 每次原生登录再跑一次：app 被系统杀掉重开时 dinit 可能已经没了。
        # 幂等（在跑就直接退出），所以不会干扰已有的会话。
        environment.loginHook = "${dinitStart}/bin/dinit-start";
      };
    };
}
