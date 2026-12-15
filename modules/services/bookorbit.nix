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

      # OIDC 客户端凭据：明文给 BookOrbit（它存进自己的数据库），pbkdf2 摘要给
      # authelia（它的 YAML 只收摘要）。跟 gitea / immich 同一个套路。
      oidcGen = config.clan.core.vars.generators.bookorbit-oidc;

      # BookOrbit 只认「{APP_URL}/oauth2-callback」这一个网页回调地址
      # （server/src/modules/auth/oidc/redirect-uri.ts 里的白名单），
      # 改 APP_URL 时这里必须一起改，否则 authelia 那边和 BookOrbit 对不上。
      oidcCallback = "${appUrl}/oauth2-callback";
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

      # authelia 侧的 OIDC 客户端。BookOrbit 的 provider 配置存在它自己的数据库里
      # （管理页 Settings → Admin → OIDC / SSO 填），所以这里只能配 IdP 这一半；
      # 管理页要填的 issuer / client id / secret 写在文件末尾的注释里。
      clan.core.vars.generators.bookorbit-oidc = {
        files.client-secret = { };
        files.client-secret-hash.secret = false;
        runtimeInputs = with pkgs; [
          coreutils
          openssl
          gnused
        ];
        script = ''
          openssl rand -hex 32 | tr -d '\n' > "$out/client-secret"
          ${pkgs.authelia}/bin/authelia crypto hash generate pbkdf2 --variant sha512 \
            --password "$(cat "$out/client-secret")" |
            sed 's/^Digest: //' > "$out/client-secret-hash"
        '';
      };

      my.authelia.oidcClients = [
        {
          client_id = "bookorbit";
          client_name = "BookOrbit";
          client_secret = oidcGen.files.client-secret-hash.value;
          public = false;
          # BookOrbit 换 token 时把 client_secret 放在 form body 里
          # （oidc-token-client.service.ts：client_secret_post，不做 HTTP Basic）。
          token_endpoint_auth_method = "client_secret_post";
          # 前端 initiateLogin() 永远带 S256 challenge；authelia 里只要
          # pkce_challenge_method 非空就等于强制 PKCE（client.go 的
          # RequirePKCE: RequirePKCE || PKCEChallengeMethod != ""），所以声明方法、
          # 不额外强制。authelia 默认方法不是 S256，不写这行网页端会报
          # invalid code challenge method。
          require_pkce = false;
          pkce_challenge_method = "S256";
          redirect_uris = [
            oidcCallback
            # iOS/Android 官方 App 用的自定义 scheme，等于 BookOrbit 服务端
            # NATIVE_REDIRECT_URI 的默认值。不用 App 可以删掉这一行。
            "bookorbit://oauth2-callback"
          ];
          # openid 必须列在这里：authelia 只放行「客户端 scopes 里声明过的」，
          # 请求里带了没声明的 scope 会直接拒：
          #   The OAuth 2.0 Client is not allowed to request scope 'openid'
          # （配置校验里那条「scopes 不许有 openid」只针对 client_credentials
          # 授权模式，authorization_code 的客户端就是要写，memos/immich 同样。）
          #
          # groups 是管理页「Group Mappings」的前提：不请求这个 scope，
          # userinfo 里就没有 groups claim，组映射永远匹配不到东西。
          scopes = [
            "openid"
            "profile"
            "email"
            "groups"
          ];
          # 家里没开 TOTP；以后想强制二次验证改成 "two_factor"。
          authorization_policy = "one_factor";
          id_token_signed_response_alg = "RS256";
          access_token_signed_response_alg = "none";
          # BookOrbit 直接 GET userinfo 当 JSON 解析，必须是未签名的
          userinfo_signed_response_alg = "none";
        }
      ];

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
          # home-server 上 *.lubui.com 由本地 dnsmasq 答成 192.168.1.7
          # （modules/services/dnsmasq.nix），也就是私网地址。BookOrbit 服务端自己
          # 去拉 discovery / JWKS，默认把私网 issuer 当 SSRF 打回去（NODE_ENV 是
          # production，所以连「dev 模式自动放开」都没有）。不设这个，管理页点
          # 「Test」会报 "resolves to a private or local network address"。
          OIDC_ALLOW_LOCAL_ISSUERS = "true";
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

      # BookOrbit 侧的 provider 只能在自己的管理页建（存在它的数据库 oidc_providers
      # 表里，没有环境变量入口），部署后去 Settings → Admin → OIDC / SSO →
      # Add Provider 填这些值：
      #
      #   Slug            authelia
      #   Display Name    Authelia
      #   Issuer URI      ${config.my.authelia.url}
      #   Client ID       bookorbit
      #   Client Secret   clan vars get home-server bookorbit-oidc/client-secret
      #   Scopes          openid profile email groups
      #   Claim Mapping   默认值即可（preferred_username / name / email / groups）
      #   Auto-Provision  按需开；已有本地账号想绑过来就同时开 Allow local
      #                   account linking
      #
      # 填完先点「Test」确认能拉到 discovery，再回列表把 provider 启用。
    };
}
