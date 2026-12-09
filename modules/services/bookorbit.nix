{
  flake.nixosModules.bookorbit =
    {
      config,
      pkgs,
      ...
    }:
    let
      # nixpkgs 里 bookorbit 的默认端口是 3000，这台机器上 gitea 已经占了
      # （services.gitea 没改 httpPort），所以换一个没被占用的。
      port = 3130;

      domain = "bookorbit.lubui.com";

      # 对外地址：nginx 的 https 监听端口是 8443（modules/services/nginx.nix）。
      # 找回密码的邮件链接、Kobo 同步端点都从这个值拼出来，写错就指向打不开的地址。
      appUrl = "https://${domain}:8443";

      # 书库放在模块给的 StateDirectory（StateDirectory = "bookorbit"，
      # /var/lib/bookorbit 由 systemd 自动建好并 chown 给 bookorbit 用户）下面，
      # 不用 tmpfiles 也不用 ReadWritePaths：故意不碰 /mnt/hdd，/var/lib 这个路径
      # 在 sandbox 里本来就属于可写的 StateDirectory。
      #
      # 目录本身不用提前建：网页里「新建书库」的目录选择器会在下面建子目录。
      libraryDir = "/var/lib/bookorbit/books";

      gen = config.clan.core.vars.generators.bookorbit;
      envFile = gen.files.env.path;
    in
    {
      # 凭据只以 EnvironmentFile 的形式交给 systemd（nix store 里没有明文）。
      # 取值的办法：clan vars get home-server bookorbit/env
      #
      # 三个 *_ENCRYPTION_KEY 必须一次生成、之后不能改：换掉以后网页里已经保存的
      # SMTP 密码、书源/下载器凭据、AI provider key 全部解不开，只能重填。所以
      # 这里一次性都生成好，哪怕暂时用不上（Kobo/Kindle 邮件、AI、书源功能都会用到）。
      clan.core.vars.generators.bookorbit = {
        files.env = { };
        runtimeInputs = [ pkgs.openssl ];
        script = ''
          {
            echo "JWT_SECRET=$(openssl rand -hex 32)"
            echo "SETUP_BOOTSTRAP_TOKEN=$(openssl rand -hex 32)"
            echo "EMAIL_ENCRYPTION_KEY=$(openssl rand -hex 32)"
            echo "BOOK_REQUEST_ENCRYPTION_KEY=$(openssl rand -hex 32)"
            echo "AI_ENCRYPTION_KEY=$(openssl rand -hex 32)"
          } >$out/env
        '';
      };

      services.bookorbit = {
        enable = true;
        environmentFile = envFile;
        environment = {
          # 上游 docker-compose 也设这个。不设就是 development：跳过生产环境校验，
          # 并且 NODE_ENV !== production 时 SETUP_BOOTSTRAP_TOKEN 可以不填。
          NODE_ENV = "production";
          # 只监听回环，对外统一走 nginx。
          HOST = "127.0.0.1";
          PORT = port;
          APP_URL = appUrl;
          # 反代后面才能拿到真实客户端 IP / 协议。HOST 已经锁在 127.0.0.1，
          # 外部客户端伪造不了 X-Forwarded-For。
          TRUST_PROXY = "true";
          # 网页里「新建书库」的目录选择器只允许在书库根目录下浏览，
          # 不暴露整机文件系统。
          LIBRARY_BROWSE_ROOT = libraryDir;
        };
      };

      services.nginx.virtualHosts."${domain}" = {
        addSSL = true;
        useACMEHost = "lubui.com";

        locations."/" = {
          proxyPass = "http://127.0.0.1:${toString port}";
          proxyWebsockets = true;
          extraConfig = ''
            # 上传/下载一本书就是几百 MB 到 1G+，别整份读进 nginx 的临时缓冲
            # （全局 clientMaxBodySize 是 1G，见 modules/services/nginx.nix）。
            proxy_request_buffering off;
            proxy_buffering off;
          '';
        };
      };
    };
}
