{
  flake.nixosModules.capdrop =
    {
      self',
      lib,
      ...
    }:
    let
      nur = self'.packages;
      # capdrop 默认链接用 https://capdrop.lubui.com:8443（见 secret-input CLI）；
      # 机器上 *.lubui.com 由 nginx 的 8443 端口 + 通配符证书提供。
      domain = "capdrop.lubui.com";
      port = 8137;
    in
    {
      systemd.services.capdrop-relay = {
        description = "capdrop relay (out-of-band secret input for CLI agents)";
        after = [ "network.target" ];
        wantedBy = [ "multi-user.target" ];

        environment = {
          RELAY_LISTEN = "127.0.0.1:${toString port}";
          TTL_SECONDS = "600";
          MAX_BODY_BYTES = "65536";
          MAX_REQUESTS = "10000";
        };

        serviceConfig = {
          Type = "simple";
          Restart = "on-failure";
          RestartSec = "3s";
          DynamicUser = true;
          ExecStart = lib.getExe nur.capdrop;

          # 纯内存、不写盘，不需要 StateDirectory；把能收紧的都收紧。
          NoNewPrivileges = true;
          PrivateTmp = true;
          PrivateDevices = true;
          ProtectSystem = "strict";
          ProtectHome = true;
          ProtectClock = true;
          ProtectHostname = true;
          ProtectKernelTunables = true;
          ProtectKernelModules = true;
          ProtectControlGroups = true;
          RestrictSUIDSGID = true;
          RestrictRealtime = true;
          LockPersonality = true;
          RestrictAddressFamilies = [
            "AF_INET"
            "AF_INET6"
          ];
          SystemCallFilter = [ "@system-service" ];
          SystemCallErrorNumber = "EPERM";
        };
      };

      services.nginx.virtualHosts.${domain} = {
        addSSL = true;
        useACMEHost = "lubui.com";

        # 不挂 authelia forward-auth：链接要能在手机浏览器直接打开，
        # 鉴权靠链接里的随机 cap；页面和 API 都在上面。
        locations."/" = {
          proxyPass = "http://127.0.0.1:${toString port}";
          proxyWebsockets = false;
        };
      };
    };
}
