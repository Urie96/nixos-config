# Pots（pi-durable-bot）网关：主用户的 systemd 用户服务，包来自 pkgs/pi-durable-bot（nixpkgs-stable 构建）。
#
# 以前这个 unit 由 `pots service install` 自己写进 ~/.config/systemd/user/pots.service，
# ExecStart 里写死了当时解析出的 node 和 pnpm store 路径（带版本号），升级 pots 或
# node 后路径就旧了。这里改由 Home Manager 生成同名 unit：
#   · ExecStart 指向 pkgs/pi-durable-bot 的 store 路径，随包更新（package-update PR）变化；
#   · HM 生成的是 ~/.config/systemd/user/pots.service 的符号链接，正好接替旧文件
#     （backupFileExtension 会把旧文件挪成 .backup），不用手工 `pots service uninstall`；
#   · 包路径变了 unit 内容就变，HM 激活时的 sd-switch 会重启它；
#   · PATH 不再写死：用户 systemd manager 的环境里已有 /etc/profiles/per-user/urie/bin
#     和系统 profile，agent 用的工具随 HM 和系统一起更新。
#
# 之后不要再运行 `pots service install/uninstall`：那会把 HM 的符号链接换成自己写的
# 普通文件，脱离 Nix 管理。看状态用 `systemctl --user status pots`。
{ self, ... }:
{
  flake.homeModules.pots =
    {
      config,
      lib,
      self',
      ...
    }:
    let
      pots = self'.packages.pi-durable-bot;
    in
    {
      # CLI（pots chat / status / logs）也装进 home profile。
      home.packages = [ pots ];

      systemd.user.services.pots = {
        Unit = {
          Description = "Pots gateway (pi-durable-bot)";
          After = [ "network-online.target" ];
          Wants = [ "network-online.target" ];
          StartLimitIntervalSec = 0;
        };
        Service = {
          Type = "simple";
          WorkingDirectory = "${config.home.homeDirectory}/.pots";
          ExecStart = "${pots}/bin/pots start";
          Restart = "always";
          RestartSec = 5;
          KillSignal = "SIGTERM";
          TimeoutStopSec = 30;
          OOMPolicy = "continue";

          # 非凭据的运行配置（SEARXNG_URL、IMAGE_GEN_PROVIDER 等）全部从
          # `home.sessionVariables` 透传进 unit：unit 的父进程是 systemd --user，
          # 不是 shell，拿不到 hm-session-vars.sh，也不该只靠 fish 的 set -gx。
          # 这样 pi / scene 里改一处，交互 shell 和 pots 就是同一份值，不会漂。
          # 凭据（SEARXNG_API_KEY、模型 key）不进这里，走 api-keys 的
          # EnvironmentFile，见下面两个 class 模块。
          Environment = lib.mapAttrsToList (
            name: value: "${name}=${toString value}"
          ) (lib.filterAttrs (_: value: value != null) config.home.sessionVariables);
        };
        Install.WantedBy = [ "default.target" ];
      };
    };

  flake.nixosModules.pots-home =
    { config, ... }:
    let
      pagePort = 36945;
    in
    {
      hm = {
        imports = [ self.homeModules.pots ];

        home.file.".pots/settings.json".text = builtins.toJSON {
          publicUrl = "https://pots.lubui.com:8443";
          pagePort = pagePort;
        };

        # 凭据（含 OPENLIST_TOKEN、模型 key）全部走 api-keys 的 systemd 版渲染：
        # 一份 clan vars → `api-keys.env`，挂给 unit（值不在 Nix store 里，也不经过
        # shell），不放 user session/env.d，避免所有进程都能看到 key。
        # EnvironmentFile 只在 unit 启动时读，换 key 后要
        # `systemctl --user restart pots`（unit 定义没变，sd-switch 不会重启）。
        systemd.user.services.pots.Service.EnvironmentFile = [
          config.sops.templates."api-keys.env".path
        ];
      };

      # 没登录也要跑：用户 systemd manager 随开机启动。
      users.users.${config.my.mainUser.name}.linger = true;

      # Pots 页面服务（~/.pots/settings.json 的 pagePort，由 Nix 固定为 ${toString pagePort}）走 nginx 的
      # 泛域名 https://*.lubui.com:8443。Pots 按 publicUrl 的 host（带 :8443）
      # 校验 Host / X-Forwarded-Host，所以不能用 recommendedProxySettings
      # （它传的 Host 不带端口），要像 umami/openlist 那样自己写。
      services.nginx.virtualHosts."pots.lubui.com" = {
        addSSL = true;
        useACMEHost = "lubui.com";

        locations."/" = {
          proxyPass = "http://127.0.0.1:${toString pagePort}";
          proxyWebsockets = true;
          recommendedProxySettings = false;
          extraConfig = ''
            proxy_set_header Host $host:$server_port;
            proxy_set_header X-Real-IP $remote_addr;
            proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
            proxy_set_header X-Forwarded-Proto $scheme;
            proxy_set_header X-Forwarded-Host $host:$server_port;
            proxy_set_header X-Forwarded-Server $host;
            proxy_buffering off;
          '';
        };
      };

    };

  # system-manager 这边只有 devbox：公司内网的开发机，没有域名也没有证书
  # （也不在公网），所以页面地址直接用它的内网 IP，按「当公网地址」对待：
  #
  #   http://10.37.107.28:36945
  #
  # pots 的页面服务写死了只听 127.0.0.1（见 pi-durable-bot 的 pages/host.js），
  # 所以在前面加一层纯 TCP 转发：systemd socket 占住 <地址>:<pagePort>，
  # systemd-socket-proxyd 把连接原样转给 127.0.0.1:<pagePort>。走 TCP 而不是
  # nginx 是因为不需要改写头部：Host / Upgrade 原样透传，pots 的 Host / Origin
  # 同源校验和桌面端 WebSocket 都照旧（home-server 那边用 nginx 是为了终止
  # TLS，这里没有证书）。
  flake.sysModules.pots-work =
    {
      config,
      ...
    }:
    let
      pagePort = 36945;
      # 公司内网的固定地址，直接写死（不会变，不做自动探测）。
      address = "10.37.107.28";
      # 注意 publicUrl 是明文 http：pots 把它当「前面有反向代理终止了 TLS」，
      # 于是不再开 Quick Tunnel，链接全部按 public 生成，setup / login / secret
      # 页（粘贴 API key）都跑在公司内网的明文上。这里接受这个代价，因为它只有
      # 内网 IP、没证书；换成域名 + 证书后应该同时改成 https 并启用 nginx 终止 TLS。
      publicUrl = "http://${address}:${toString pagePort}";
    in
    {
      hm = {
        imports = [ self.homeModules.pots ];

        # 模型 / token 凭据同样挂 EnvironmentFile（api-keys 的 systemd 版渲染），
        # 和 fish 里那份同源；代理走机器模块里的 `Service.Environment`，两份合并不冲突。
        systemd.user.services.pots.Service.EnvironmentFile = [
          config.sops.templates."api-keys.env".path
        ];

        home.file.".pots/settings.json".text = builtins.toJSON {
          inherit publicUrl pagePort;
          extensions = [ ./bjev.ts ];
        };
      };

      users.users.${config.my.mainUser.name}.linger = true;

      # 只绑这一个地址：127.0.0.1:${toString pagePort} 由 pots 自己占着，
      # 绑 0.0.0.0 会和它抢同一个端口。
      systemd.sockets.pots-public = {
        listenStreams = [ "${address}:${toString pagePort}" ];
        # 地址写死了，而 systemd 在地址贴到网卡之前 bind 会直接失败
        # （"Cannot assign requested address"，unit 进 failed），且
        # wantedBy = sockets.target 不会重试，之后页面就再也连不上，
        # 只能手工 restart 这个 socket。FreeBind 让它在地址尚未出现时
        # 也能绑上，等地址就绪就可用。
        socketConfig.FreeBind = true;
        # sockets.target 只在开机时到一次：system-manager 激活（pull-deploy
        # 切 generation）只做 daemon-reload、重启变了的 unit，最后
        # `start system-manager.target`（system-manager-engine 的
        # activate/services.rs），所以新加的 socket 不会自己被拉起，得手工
        # `systemctl start`。挂到 system-manager.target 上，每次激活都会拉起它，
        # 已经 active 时是 no-op；开机仍靠 sockets.target。
        wantedBy = [
          "sockets.target"
          "system-manager.target"
        ];
      };

      systemd.services.pots-public = {
        description = "Forward the pots page server to the company LAN (${publicUrl})";
        # 同名的 .socket 会把监听套接字交给这个 service（socket-proxyd 的
        # 标准用法：Accept=no，一个实例处理全部连接）。
        requires = [ "pots-public.socket" ];
        # 只连 127.0.0.1:pagePort，pots 还没起来时连接会被 reset：等它起来
        # 再转发，第一次访问就不会白失败一次。proxyd 自己挂掉不用 Restart，
        # 新连接会让 socket 把它重新拉起。
        wants = [ "pots.service" ];
        after = [
          "pots-public.socket"
          "pots.service"
        ];
        serviceConfig.ExecStart = "${config.systemd.package}/lib/systemd/systemd-socket-proxyd 127.0.0.1:${toString pagePort}";
      };
    };

}
