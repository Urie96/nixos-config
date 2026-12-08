let
  # 纯 stdlib 脚本（HTTP 走 urllib，JWT 用 openssl 签），所以不需要
  # python3.withPackages；openssl 由 unit 的 PATH 提供。
  #
  # 写成函数而不是 `perSystem.packages` 里建一次、module 里再去 self.packages 取：
  # NixOS module 里访问 self.packages.<system> 虽然能求值，但会把 flake 的
  # perSystem 和 nixosConfigurations 缠在一起；同一份定义两边各建一次更直白。
  mkPackage =
    pkgs:
    pkgs.stdenvNoCC.mkDerivation {
      pname = "nixbot-webhook-redeliver";
      version = "0.1.0";
      src = ./.;
      dontBuild = true;
      installPhase = ''
        install -Dm755 "$src/main.py" "$out/bin/nixbot-webhook-redeliver"
      '';
      meta.mainProgram = "nixbot-webhook-redeliver";
    };
in
{
  # GitHub App webhook 的失败重投 watchdog：为什么需要、脚本怎么判定，见 main.py
  # 顶部的注释（那里有 2026-12-07 那次 499 的具体经过）。
  #
  # 为什么单独一个 unit 而不是塞进 nixbot.service：delivery 失败的窗口恰恰包括
  # nixbot 卡住、被重启、后端 DB 抖动的时刻，兜底逻辑不能和被兜底的对象同生共死。
  #
  # 凭据完全复用 nixbot 那套（同一个 GitHub App）：appId / apiUrl /
  # appSecretKeyFile 都直接从 services.nixbot.github 读，不另立一份 source of
  # truth；私钥用 systemd 的 LoadCredential 复制进单元自己的 credentials 目录
  # （和 nixbot.service 一样），所以脚本不需要读 /run/secrets 的权限，也不需要
  # root。
  flake.nixosModules.nixbot-webhook-redeliver =
    { config, lib, pkgs, ... }:
    let
      cfg = config.services.nixbotWebhookRedeliver;
      package = mkPackage pkgs;

      # 只在 nixbot 的 GitHub App 打开时才有意义。用 attrByPath 而不是直接点
      # config.services.nixbot.github，是为了让没导入 nixbot 模块的机器也能求值
      # （那时这个选项树根本不存在）。
      github = lib.attrByPath [ "services" "nixbot" "github" ] null config;
      enabled = cfg.enable && github != null && github.enable;
    in
    {
      options.services.nixbotWebhookRedeliver = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = ''
            重投 nixbot 的 GitHub App webhook 失败 delivery。仅在
            `services.nixbot.github.enable` 为真时生效。
          '';
        };

        intervalMinutes = lib.mkOption {
          type = lib.types.ints.positive;
          default = 10;
          description = "巡检间隔（分钟）。GitHub 的投递记录保留 3 天，所以不用太频繁。";
        };

        lookbackHours = lib.mkOption {
          type = lib.types.ints.positive;
          default = 24;
          description = ''
            往回看多久的 delivery。别开太大：nixbot 的 DeliveryDeduper 是内存里的
            LRU（10000 条，重启即清空），重投太老的事件不会被去重，只能靠
            orchestrator 的 stale 判断挡住重复构建。
          '';
        };

        maxAttempts = lib.mkOption {
          type = lib.types.ints.positive;
          default = 3;
          description = "同一个 delivery（按 guid 聚合）每轮最多重投几次（nixbot 又收下别的 delivery 后本轮计数清零）。";
        };

        maxTotalAttempts = lib.mkOption {
          type = lib.types.ints.positive;
          default = 12;
          description = ''
            同一个 delivery 累计重投上限，不会被「服务恢复」清零。用来兜住那种每次都
            5xx 的 delivery（payload 本身有问题）：没有这道闸，maxAttempts 的清零机制
            会让它「放弃 → 恢复 → 再投」无限循环。
          '';
        };

        cooldownMinutes = lib.mkOption {
          type = lib.types.ints.positive;
          default = 20;
          description = ''
            同一个 delivery 两次重投之间的最小间隔。默认比 intervalMinutes 大，
            这样 nixbot 一时半会儿缓不过来时不会在一两个周期里烧光 maxAttempts。
          '';
        };
      };

      config = lib.mkIf enabled {
        # 装进 system profile，方便手动确认要投哪些：
        #   sudo nixbot-webhook-redeliver --app-id <id> \
        #     --private-key /run/secrets/... --state-file /tmp/state.json --dry-run --verbose
        environment.systemPackages = [ package ];

        systemd.services.nixbot-webhook-redeliver = {
          description = "Redeliver failed GitHub App webhook deliveries for nixbot";
          wants = [ "network-online.target" ];
          after = [ "network-online.target" ];
          # openssl 只用来签 JWT。
          path = [
            pkgs.python3
            pkgs.openssl
          ];
          script = ''
            exec ${package}/bin/nixbot-webhook-redeliver \
              --api-url ${lib.escapeShellArg github.apiUrl} \
              --app-id ${toString github.appId} \
              --private-key "$CREDENTIALS_DIRECTORY/github-app-secret-key" \
              --state-file "$STATE_DIRECTORY/state.json" \
              --lookback-hours ${toString cfg.lookbackHours} \
              --max-attempts ${toString cfg.maxAttempts} \
              --max-total-attempts ${toString cfg.maxTotalAttempts} \
              --cooldown-minutes ${toString cfg.cooldownMinutes}
          '';
          serviceConfig = {
            # oneshot：timer 触发一次跑一轮就退出。systemd 对已经在跑的 oneshot
            # 再触发 start 是 no-op，不会并发。
            Type = "oneshot";
            User = "nixbot";
            Group = "nixbot";
            # 重投计数（每条 guid 投过几次、上次什么时候）。0700 是因为它和
            # nixbot 的 StateDirectory 同级别，里面没有需要暴露的东西。
            StateDirectory = "nixbot-webhook-redeliver";
            StateDirectoryMode = "0700";
            LoadCredential = [ "github-app-secret-key:${github.appSecretKeyFile}" ];

            # 只需要出站 HTTPS 到 api.github.com。DNS 走 AF_INET/AF_INET6，
            # AF_UNIX 留给 libc 的 nss/getent 兜底。
            RestrictAddressFamilies = [
              "AF_INET"
              "AF_INET6"
              "AF_UNIX"
            ];
            ProtectSystem = "strict";
            ProtectHome = true;
            PrivateTmp = true;
            PrivateDevices = true;
            ProtectKernelTunables = true;
            ProtectKernelModules = true;
            ProtectControlGroups = true;
            ProtectClock = true;
            ProtectHostname = true;
            ProtectProc = "invisible";
            RestrictNamespaces = true;
            RestrictRealtime = true;
            RestrictSUIDSGID = true;
            LockPersonality = true;
            RemoveIPC = true;
            NoNewPrivileges = true;
            CapabilityBoundingSet = [ "" ];
            SystemCallArchitectures = "native";
            SystemCallFilter = [
              "@system-service"
              "~@privileged"
            ];
          };
        };

        systemd.timers.nixbot-webhook-redeliver = {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            # 单调计时器：开机 5 分钟后第一轮，之后「上一轮跑完 + intervalMinutes」
            # 再跑下一轮。没有 Persistent：那条只对 OnCalendar= 生效（它能把错过
            # 的触发补在开机后），单调计时器上写了是死配置。开机补跑由 OnBootSec
            # 负责。
            OnBootSec = "5min";
            OnUnitActiveSec = "${toString cfg.intervalMinutes}min";
            # 别和 nixbot 的构建/部署高峰撞在同一秒；也让重投时间点分散一点。
            RandomizedDelaySec = "1min";
          };
        };
      };
    };

  perSystem =
    { pkgs, ... }:
    {
      # 也能单独构建/检查：nix build .#nixbot-webhook-redeliver
      packages.nixbot-webhook-redeliver = mkPackage pkgs;
    };
}
