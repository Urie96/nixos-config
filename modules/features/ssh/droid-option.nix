{
  # sshd 在 nix-on-droid 上是 dinit 管的系统服务（见 modules/options/droid-dinit.nix），
  # 不是 systemd（Android 上没有）。
  flake.droidModules.common =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.services.openssh;

      inherit (lib)
        concatMapStrings
        concatStringsSep
        mkEnableOption
        mkIf
        mkOption
        types
        ;

      # droid 的服务日志：吵但不常看的用 buffer（`dinitctl catlog sshd` 看），
      # 落到 dinit.logDir 的文件对手机存储不友好（dinit 不轮转）。
      # 见 modules/options/droid-dinit.nix 顶部。
      sshdRun = pkgs.writeScriptBin "service-sshd-run" ''
        #!${pkgs.runtimeShell}

        # 先收掉可能以旧 master 形式活着的 sshd（上一代 dinit 被
        # kill -9 时 sshd 会被 reparent 到 init 而继续跑，端口就占住了）。
        # 只匹配 master（"sshd -D -e -f ..."），不碰会话进程
        # （"sshd: user@pts/N"），所以已建立的连接不受影响。
        master_pattern="sshd -D -e -f /etc/ssh/sshd_config"

        for pid in $(${pkgs.procps}/bin/pgrep -f "$master_pattern" 2>/dev/null || true); do
          kill "$pid" 2>/dev/null || true
        done

        # 等（有上限）旧 master 释放端口，赖着不走就 KILL。
        waited=0
        while ${pkgs.procps}/bin/pgrep -f "$master_pattern" > /dev/null 2>&1; do
          if [ "$waited" -ge 20 ]; then
            for pid in $(${pkgs.procps}/bin/pgrep -f "$master_pattern" 2>/dev/null || true); do
              kill -KILL "$pid" 2>/dev/null || true
            done
            break
          fi
          ${pkgs.coreutils}/bin/sleep 1
          waited=$((waited + 1))
        done

        exec ${pkgs.openssh}/bin/sshd -D -e -f /etc/ssh/sshd_config
      '';
    in
    {
      options.services.openssh = {
        enable = mkEnableOption "the OpenSSH daemon (sshd) as a dinit service";

        ports = mkOption {
          type = types.listOf types.int;
          default = [ 8022 ];
          description = "TCP ports sshd listens on.";
        };

        authorizedKeys = mkOption {
          type = types.listOf types.str;
          default = [ ];
          example = [ "ssh-ed25519 AAAA... user@host" ];
          description = ''
            SSH public keys authorized for the nix-on-droid user. Written to
            `/etc/ssh/authorized_keys.d/${config.user.userName}`, which
            `AuthorizedKeysFile` includes via the `%u` expansion.
          '';
        };

        extraConfig = mkOption {
          type = types.lines;
          default = "";
          description = "Extra lines appended to sshd_config.";
        };
      };

      config = mkIf cfg.enable {
        environment.etc."/ssh/sshd_config".text = ''
          ${concatMapStrings (port: "Port ${toString port}\n") cfg.ports}
          AuthorizedKeysFile %h/.ssh/authorized_keys /etc/ssh/authorized_keys.d/%u

          PubkeyAuthentication yes
          PasswordAuthentication no
          StrictModes no

          Subsystem sftp ${pkgs.openssh}/libexec/sftp-server -e
          ${cfg.extraConfig}
        '';

        environment.etc."ssh/authorized_keys.d/${config.user.userName}".text =
          concatStringsSep "\n" cfg.authorizedKeys;

        # 主机密钥：switch 时缺就生成一次（activationBefore 保证早于 dinit 起来，
        # 所以 run 脚本里不用再检查/生成）。
        build.activationBefore.sshdHostKeys = ''
          if [ ! -f /etc/ssh/ssh_host_ed25519_key ]; then
            $DRY_RUN_CMD mkdir --parents /etc/ssh
            $DRY_RUN_CMD ${pkgs.openssh}/bin/ssh-keygen -t ed25519 -f /etc/ssh/ssh_host_ed25519_key -N ""
          fi
        '';

        # 如果 dinit 实例没被启用（或者 droid 模块没导入），别静默定义一个没人托管的服务。
        assertions = [
          {
            assertion = config.dinit.enable or false;
            message = ''
              `services.openssh` 需要一个服务管理器。
              Set `dinit.enable = true;`（modules/options/droid-dinit.nix）。
            '';
          }
        ];

        # 服务描述由 Home Manager 的 dinit 后端写进 ~/.config/dinit.d；
        # 实例由 modules/options/droid-dinit.nix 拉起。
        home-manager.config.dinit.services.sshd = {
          command = sshdRun;
          # sshd 崩溃了要一直拉回来，不要 dinit 默认的「10 秒内 3 次就放弃」。
          restart-limit-count = 0;
          restart-delay = 1;
          log-type = "buffer";
          log-buffer-size = 262144;
        };

        environment.packages = [
          pkgs.openssh
          pkgs.procps
        ];
      };
    };
}
