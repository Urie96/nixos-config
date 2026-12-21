# Pots（pi-durable-bot）网关：主用户的 systemd 用户服务，包来自 nur-packages。
#
# 以前这个 unit 由 `pots service install` 自己写进 ~/.config/systemd/user/pots.service，
# ExecStart 里写死了当时解析出的 node 和 pnpm store 路径（带版本号），升级 pots 或
# node 后路径就旧了。这里改由 Home Manager 生成同名 unit：
#   · ExecStart 指向 nur-packages 的 store 路径，随 flake.lock 里的 nur-packages 升级；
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
      inputs',
      ...
    }:
    let
      pots = inputs'.nur-packages.packages.pi-durable-bot;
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
        };
        Install.WantedBy = [ "default.target" ];
      };
    };

  flake.nixosModules.pots =
    { config, ... }:
    let
      pagePort = 36945;
    in
    {
      hm.imports = [ self.homeModules.pots ];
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

      home.file.".pots/settings.json".text = builtins.toJSON {
        publicUrl = "https://pots.lubui.com:8443";
        pagePort = pagePort;
      };
    };

  flake.sysModules.pots = {
    hm.imports = [ self.homeModules.pots ];
  };

}
