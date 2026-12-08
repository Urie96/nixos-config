{
  flake.nixosModules.music-tag-web =
    {
      config,
      inputs',
      lib,
      pkgs,
      ...
    }:
    let
      nur = inputs'.nur-packages.packages;

      # 包布局见 nur-packages:pkgs/music-tag-web/default.nix —— 后端是单二进制
      # `mtw`（无运行时依赖），前端是静态站点在 $out/share/public，由 nginx 托管。
      pkg = nur.music-tag-web;

      port = 8080;

      # 曲库根目录。现在由 navidrome（只读）和 mtw（读写）共用这一个目录：
      #   - 目录 2775 + setgid，owner 是 mtw 的服务用户、组是 music；
      #   - mtw 的 UMask=0002，新建文件 0664 / 目录 0775，组可写、其他人可读；
      #   - navidrome 侧靠 other 位读（它的 unit 有 PrivateUsers=true，别家 uid
      #     在它的用户命名空间里都映射成 nobody，组权限指望不上，只能靠 world 位）。
      musicDir = "/var/lib/music";

      user = "music-tag-web";
      stateDir = "/var/lib/${user}";
    in
    {
      # 曲库目录的组：mtw 写、navidrome 读，主用户也能直接往里加文件（不用 sudo）。
      users.groups.music = { };

      users.groups.${user} = { };
      # 主用户（urie）也进 music 组：往曲库 rsync / 拖文件不用 sudo。
      # 用 `//` 而不是另起一个 `users.users = ...`：同一个文件里
      # `users.users.<name>` 和 `users.users = {...}` 是纯 Nix 的重复属性错误。
      users.users = {
        ${user} = {
          description = "music-tag-web (mtw) music library tag editor";
          isSystemUser = true;
          group = user;
          extraGroups = [ "music" ];
          home = stateDir;
        };
      }
      // lib.optionalAttrs (config.my.mainUser.name != null) {
        ${config.my.mainUser.name} = {
          extraGroups = [ "music" ];
        };
      };

      # 目录先用 tmpfiles 建好并定好权限，再让服务起来。
      # 注意 navidrome 模块自己也有一条 MusicFolder 的 tmpfiles 规则，但它的
      # mode/user/group 全带 ":" 前缀（只对新建的 inode 生效），已存在的目录
      # 不会被它改回 0700 navidrome:navidrome。
      systemd.tmpfiles.rules = [
        "d ${musicDir} 2775 ${user} music - -"
      ];

      systemd.services.music-tag-web = {
        description = "music-tag-web (mtw) — 音乐库标签刮削/编辑后端";
        wantedBy = [ "multi-user.target" ];
        wants = [ "network-online.target" ];
        after = [ "network-online.target" ];

        serviceConfig = {
          Type = "simple";
          User = user;
          Group = user;
          # 只监听回环，前面由 nginx 转发并做鉴权（后端自己不做认证）。
          ExecStart = lib.escapeShellArgs [
            (lib.getExe pkg)
            "--library-root"
            musicDir
            "--data-dir"
            stateDir
            "--bind"
            "127.0.0.1:${toString port}"
            "--root-label"
            "曲库"
            # 声学指纹（Acoustid）可选；不给的话 /meta 的 features.fingerprint=false，
            # 前端自动隐藏指纹按钮。
            "--fpcalc-path"
            (lib.getExe' pkgs.chromaprint "fpcalc")
          ];

          # mtw.db（处理记录）、covers/（上传封面暂存，TTL 1h）、cache/thumb/。
          StateDirectory = user;
          WorkingDirectory = stateDir;
          ReadWritePaths = [ musicDir ];

          # setgid 目录 + 0002 → 新建文件 664、目录 775，组（music）可写、
          # 其他人可读，navidrome 那边才读得到 mtw 写出来的文件。
          UMask = "0002";

          Restart = "on-failure";
          RestartSec = "5s";

          # 硬性限制：只用来读写曲库 + 出网抓在线源，别的都不需要。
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
            "AF_UNIX"
          ];
          SystemCallFilter = [ "@system-service" ];
          SystemCallErrorNumber = "EPERM";
        };
      };

      services.nginx.virtualHosts."tag.lubui.com" = {
        addSSL = true;
        useACMEHost = "lubui.com";

        # 整站过 authelia forward-auth（和 esphome / stash 同一套）：
        # 后端自己不做鉴权，登录态只认 authelia 的 session cookie。
        # 下面的 `/authelia` location 是鉴权子请求的入口（internal）。
        extraConfig = config.my.authelia.nginxForwardAuth;

        locations = {
          "/authelia" = {
            priority = 11;
            extraConfig = config.my.authelia.nginxVerifyLocation;
          };
          # 后端路由全在 /api/v1/*，同源转发，后端不开 CORS。
          "/api/" = {
            priority = 10;
            proxyPass = "http://127.0.0.1:${toString port}";
            proxyWebsockets = true;
            extraConfig = ''
              # 批量写标签/刮削的作业进度走 SSE，buffering 会把进度憋到作业结束才出。
              proxy_buffering off;
              # 批量刮削可能跑很久，别让 nginx 先掐断。
              proxy_read_timeout 1h;
            '';
          };
          # vite 产出的文件名带 hash，可以长期缓存（和上游 README 的部署建议一致）。
          "/assets/" = {
            priority = 5;
            root = "${pkg}/share/public";
            extraConfig = ''
              expires 1y;
              add_header Cache-Control "public, immutable";
            '';
          };
          "/" = {
            priority = 20;
            root = "${pkg}/share/public";
            # /jobs、/records 是前端路由，刷新时要回退到 index.html。
            tryFiles = "$uri $uri/ /index.html";
          };
        };
      };
    };
}
