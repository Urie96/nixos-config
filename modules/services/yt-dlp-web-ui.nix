{
  flake.nixosModules.yt-dlp-web-ui =
    {
      config,
      inputs',
      lib,
      pkgs,
      ...
    }:
    let
      nur = inputs'.nur-packages.packages;

      # 包布局见 nur-packages:pkgs/yt-dlp-web-ui/default.nix —— 单二进制，只提供
      # API（静态文件服务在精简时删掉了），前端是 $out/share/public 里的静态站点，
      # 由 nginx 托管。wrapper 已经把 yt-dlp / ffmpeg / deno 放进 PATH，所以这里
      # 不用再包一层，配置里的 downloader_path / js_runtime_path 直接写命令名。
      pkg = nur.yt-dlp-web-ui;

      domain = "ytdlp.lubui.com";
      port = 8531;

      user = "yt-dlp-web-ui";
      stateDir = "/var/lib/${user}";

      # 下载的视频放外挂机械盘（subvol @data，不进快照/备份）。目录全局可读，
      # jellyfin / samba / 主用户要直接读。
      downloadDir = "/mnt/hdd/downloads/yt-dlp";

      # 订阅任务的 archive.txt 落在 config.yml 所在目录（config.Instance().Dir()），
      # 所以配置必须放在可写目录里：如果把 config.yml 指到 /etc（只读），
      # yt-dlp 追加 --download-archive 会失败，订阅就永远重复下载同一期。
      # 由 preStart 把 nix 生成的配置复制进 state dir。
      settings = {
        server = {
          host = "127.0.0.1";
          port = port;
          queue_size = 2;
        };
        paths = {
          download_path = downloadDir;
          downloader_path = "yt-dlp";
          local_database_path = stateDir;
          js_runtime_path = "deno";
        };
        logging = {
          enable_file_logging = false;
          log_path = "${stateDir}/yt-dlp-webui.log";
        };
      };

      configFile = (pkgs.formats.yaml { }).generate "yt-dlp-webui-config.yml" settings;
    in
    {
      users.groups.${user} = { };
      users.users.${user} = {
        description = "yt-dlp web ui (API backend)";
        isSystemUser = true;
        group = user;
        home = stateDir;
      };

      systemd.services.${user} = {
        description = "yt-dlp Web UI — 下载队列与订阅后端";
        wantedBy = [ "multi-user.target" ];
        wants = [ "network-online.target" ];
        after = [ "network-online.target" ];

        # state dir 由 StateDirectory 建好并 chown 给服务用户，这里再覆盖配置。
        preStart = ''
          ${pkgs.coreutils}/bin/install -m 0640 ${configFile} ${stateDir}/config.yml
        '';

        # yt-dlp 会往 ~/.cache/yt-dlp 写缓存；HOME 指到 state dir，
        # 否则默认的 /var/empty 不可写。
        environment = {
          HOME = stateDir;
        };

        serviceConfig = {
          Type = "simple";
          User = user;
          Group = user;
          # 只监听回环，前面由 nginx 转发；后端自己不做认证（JWT / OIDC 已移除）。
          ExecStart = "${lib.getExe pkg} --conf ${stateDir}/config.yml";

          # bolt.db、config.yml、archive.txt 都在这里（@varlib 会被 btrbk 备份，
          # 都是小文件，留着无妨）。
          StateDirectory = user;
          WorkingDirectory = stateDir;
          ReadWritePaths = [ downloadDir ];

          Restart = "on-failure";
          RestartSec = "5s";
          # 停止时把 cgroup 里的 yt-dlp 子进程一起收掉；下载中的 .part 会留着，
          # 下次点重试还能续传。
          KillMode = "control-group";
          TimeoutStopSec = "30s";

          # 只需要出网 + 写下载目录/state dir，其余都关掉。
          # 注意别加 MemoryDenyWriteExecute：yt-dlp 的 JS 运行时（deno）要 mmap
          # 可执行内存，开了就直接起不来。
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

        # /mnt/hdd 是 nofail 挂的：没插盘时让服务起不来，而不是把视频写进根分区。
        unitConfig.RequiresMountsFor = [ downloadDir ];
      };

      systemd.tmpfiles.rules = [
        "d ${downloadDir} 0755 ${user} ${user} - -"
      ];

      services.nginx.virtualHosts.${domain} = {
        addSSL = true;
        useACMEHost = "lubui.com";

        # 整站过 authelia forward-auth（和 tag / aria 同一套）：后端不做鉴权，
        # 登录态只认 authelia 的 session cookie。
        extraConfig = config.my.authelia.nginxForwardAuth;

        locations = {
          "/authelia" = {
            priority = 11;
            extraConfig = config.my.authelia.nginxVerifyLocation;
          };

          # 后端所有路由同源转发：REST（/api/v1）、JSON-RPC（/rpc）、日志 SSE、
          # 文件浏览/播放、状态、订阅、pipeline。前端只用相对路径，所以必须同源。
          "~ ^/(api|rpc|log|status|filebrowser|subscriptions|pipelines)(/|$)" = {
            priority = 10;
            proxyPass = "http://127.0.0.1:${toString port}";
            extraConfig = ''
              # /api/v1/events 和 /log/sse 是 SSE：buffering 会把事件憋到连接结束。
              proxy_buffering off;
              # 大文件下载 / 播放是流式的，别让 nginx 先掐断。
              proxy_read_timeout 1h;
            '';
          };

          # vite 产出的文件名带 hash，可以长期缓存。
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
            # 前端是 hash 路由，刷新任意页面都要回退到 index.html。
            tryFiles = "$uri $uri/ /index.html";
          };
        };
      };
    };
}
