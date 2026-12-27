{
  flake.nixosModules.papiro =
    {
      config,
      lib,
      pkgs,
      self',
      ...
    }:
    let
      nur = self'.packages;

      # 和 paperless 一样用本地端口，对外统一走 nginx（8443）。
      port = 3118;
      domain = "papiro.lubui.com";
      publicUrl = "https://${domain}:8443";

      stateDir = "/var/lib/papiro";

      # 自定义 AI system prompt：要求尽量打上人员标签（杨锐、杨竹韵、胡悦）。
      systemPrompt = ./system-prompt.md;

      # 前端 dist 由 nix 包安装到 share/papiro/web，nginx 直接作为静态文件提供；
      # Rust 二进制只处理 API、MCP、OAuth 和公开分享链接。
      webRoot = "${nur.papiro}/share/papiro/web";

      oidcGen = config.clan.core.vars.generators.papiro-oidc;
      oidcCallback = "${publicUrl}/api/auth/oidc/callback";

      papiroProxy = {
        proxyPass = "http://127.0.0.1:${toString port}";
        proxyWebsockets = true;

        # 和 paperless 一样把带端口的 Host 传给后端：papiro 用
        # X-Forwarded-Host / Host 拼链接预览和 OAuth 回调地址，而 nginx 的
        # recommendedProxySettings 只传不带端口的 $host。
        recommendedProxySettings = false;
        extraConfig = ''
          proxy_set_header Host $host:$server_port;
          proxy_set_header X-Real-IP $remote_addr;
          proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
          proxy_set_header X-Forwarded-Proto $scheme;
          proxy_set_header X-Forwarded-Host $host:$server_port;
          proxy_set_header X-Forwarded-Server $host;
          proxy_redirect off;

          # 上传大 PDF / SSE 事件流都别被缓冲或默认超时掐掉
          proxy_buffering off;
          proxy_read_timeout 300s;
          proxy_send_timeout 300s;
        '';
      };

      # —— OCR：ocrmypdf + RapidOCR（PP-OCRv6），替掉内置 tesseract ——
      #
      # 与 modules/services/paperless.nix 里同一个插件（Urie96/ocrmypdf-paddle-plugin）
      # 和同一个思路：ocrmypdf 启动时会执行 `tesseract --version` 做 check_options，
      # 用桩脚本满足它，避免把 ~1 GiB tessdata 拖进闭包；插件通过 PYTHONPATH 里的
      # dist-info 自动注册（get_ocr_engine 是 firstresult hook，后注册先调用）。
      #
      # 注意：这里用 pkgs.python3.pkgs（unstable）而不是 stable 那套，和 paperless
      # 一样，避免为 OCR 再单独养一份 python 包集。
      tesseractStub = pkgs.writeShellScriptBin "tesseract" ''
        case "''${1:-}" in
          --list-langs) printf 'List of available languages:\neng\n' ;;
          *) echo "tesseract 5.5.5" ;;
        esac
      '';

      ps = pkgs.python3.pkgs.overrideScope (
        _final: prev: {
          ocrmypdf = (prev.ocrmypdf.override { tesseract = tesseractStub; }).overrideAttrs (_: {
            # buildPythonPackage maps doCheck -> doInstallCheck；两处都关掉，
            # 否则测试套件会拿桩 tesseract 跑。
            doCheck = false;
            doInstallCheck = false;
          });
        }
      );

      rapidocrPlugin = ps.buildPythonPackage {
        pname = "ocrmypdf-rapidocr";
        version = "0.3.0";
        pyproject = true;
        src = pkgs.fetchFromGitHub {
          owner = "Urie96";
          repo = "ocrmypdf-paddle-plugin";
          rev = "a0c11cd5065cba357d4e2305c79b3eae4c949380";
          hash = "sha256-5GEwFt27cZEdKH1jE7BvytuHmdaQUY/BkyqOg8sufS4=";
        };
        build-system = [ ps.setuptools ];
        dependencies = with ps; [
          ocrmypdf
          rapidocr
          onnxruntime
          pillow
        ];
        nativeCheckInputs = [ ps.pytest ];
        doCheck = true;
        pythonImportsCheck = [ "ocrmypdf_rapidocr" ];
      };

      ocrmypdfRapidocr = pkgs.writeShellApplication {
        name = "ocrmypdf";
        text = ''
          export PYTHONNOUSERSITE=1
          export PYTHONPATH=${
            ps.makePythonPath [
              ps.ocrmypdf
              rapidocrPlugin
            ]
          }
          exec ${ps.python}/bin/python -m ocrmypdf "$@"
        '';
      };

      # 上游 scripts/ocr-ocrmypdf.sh 的副本，只把 LANGS 改成 chi_sim+eng。
      # 脚本依赖 ocrmypdf / pdftotext / magick / exiftool，都在 wrapper 的 PATH 里。
      ocrScript = pkgs.writeShellApplication {
        name = "papiro-ocr";
        runtimeInputs = [
          pkgs.bash
          pkgs.coreutils
          pkgs.gnugrep
          pkgs.poppler-utils
          pkgs.imagemagick
          pkgs.exiftool
          ocrmypdfRapidocr
        ];
        text = ''
          exec ${pkgs.bash}/bin/bash ${./ocr-ocrmypdf.sh} "$@"
        '';
      };
    in
    {
      # 首次启动的管理员密码。首次生成时交互输入，存进 clan vars；
      # 用 clan vars get home-server papiro/admin-password 查看。之后在网页里
      # 改密码即可，PAPIRO_ADMIN_PASSWORD 只在数据库还没有用户时用于 bootstrap。
      clan.core.vars.generators.papiro = {
        prompts.admin-password = {
          description = "Papiro 本地管理员 urie 的登录密码（SSO 之外的兜底账号）";
          type = "hidden";
          persist = true;
        };
        files.admin-password = { };
      };

      # OIDC 客户端凭据：明文给 papiro（EnvironmentFile），pbkdf2 摘要给 authelia
      # （它的 YAML 只收摘要，标 secret = false 以便求值期可读）。
      clan.core.vars.generators.papiro-oidc = {
        files.client-secret = { };
        files.client-secret-hash.secret = false;
        files.env = { };
        runtimeInputs = with pkgs; [
          coreutils
          openssl
          gnused
        ];
        script = ''
          umask 0077
          openssl rand -hex 32 | tr -d '\n' > "$out/client-secret"
          ${pkgs.authelia}/bin/authelia crypto hash generate pbkdf2 --variant sha512 \
            --password "$(cat "$out/client-secret")" |
            sed -n 's/^Digest: //p' | tr -d '\n' > "$out/client-secret-hash"
          printf 'PAPIRO_OIDC_CLIENT_SECRET=%s\n' "$(cat "$out/client-secret")" > "$out/env"
        '';
      };

      # 注册到 authelia 的 OIDC 客户端。papiro 走标准 OIDC 登录（Authorization Code +
      # PKCE S256），不挂 nginx forward-auth：那会挡住 /mcp 和 MCP 的 OAuth 端点。
      my.authelia.oidcClients = [
        {
          client_id = "papiro";
          client_name = "Papiro";
          client_secret = oidcGen.files.client-secret-hash.value;
          public = false;
          # papiro 用 HTTP Basic 把 client_id:client_secret 发给 token endpoint。
          token_endpoint_auth_method = "client_secret_basic";
          require_pkce = true;
          pkce_challenge_method = "S256";
          redirect_uris = [ oidcCallback ];
          scopes = [
            "openid"
            "profile"
            "email"
            "groups"
          ];
          authorization_policy = "one_factor";
          id_token_signed_response_alg = "RS256";
          access_token_signed_response_alg = "none";
          # papiro 把 userinfo 当未签名 JSON 解析
          userinfo_signed_response_alg = "none";
        }
      ];

      # admin 密码（clan vars）和 DeepSeek key（api-keys 的共享 clan var）
      # 合并成 systemd EnvironmentFile，值不进 nix store。
      sops.templates."papiro.env" = {
        content = ''
          PAPIRO_ADMIN_USER=urie
          PAPIRO_ADMIN_PASSWORD=${
            config.sops.placeholder."vars/per-machine/home-server/papiro/admin-password"
          }
          PAPIRO_LLM_API_KEY=${config.sops.placeholder."vars/shared/deepseek-api-key/key"}
        '';
        # 轮换 admin 密码 / DeepSeek key 后重启服务，让 EnvironmentFile 重新读取。
        restartUnits = [ "papiro.service" ];
      };

      systemd.services.papiro = {
        description = "Papiro document archive";
        wantedBy = [ "multi-user.target" ];
        wants = [ "network-online.target" ];
        after = [
          "network-online.target"
          "sops-install-secrets.service"
        ];

        # papiro 自己调 pdftoppm / pdfinfo（package 里也 wrap 了 poppler-utils），
        # OCR 脚本由上面的 ocrScript wrapper 自带 PATH。
        path = with pkgs; [
          bash
          coreutils
          findutils
          poppler-utils
        ];

        environment = {
          PAPIRO_LISTEN = "127.0.0.1:${toString port}";
          PAPIRO_DATA = "${stateDir}/data";
          PAPIRO_CONSUME = "${stateDir}/consume";
          PAPIRO_CONSUME_INTERVAL = "5";
          PAPIRO_OCR_SCRIPT = "${ocrScript}/bin/papiro-ocr";
          PAPIRO_OCR_THREADS = "2";
          PAPIRO_OCR_DPI = "300";
          PAPIRO_OCR_ROTATE = "true";
          PAPIRO_WORKERS = "1";
          PAPIRO_LLM_PROVIDER = "openai";
          PAPIRO_LLM_BASE_URL = "https://api.deepseek.com";
          PAPIRO_LLM_MODEL = "deepseek-flash";
          PAPIRO_LLM_AUTO = "true";
          PAPIRO_LLM_SYSTEM_PROMPT_FILE = "${systemPrompt}";
          PAPIRO_PUBLIC_URL = publicUrl;
          PAPIRO_OIDC_ISSUER = config.my.authelia.url;
          PAPIRO_OIDC_CLIENT_ID = "papiro";
          PAPIRO_OIDC_SCOPES = "openid profile email groups";
          PAPIRO_OIDC_NAME = "Authelia";
          PAPIRO_OIDC_AUTO_REGISTER = "true";
          PAPIRO_OIDC_DEFAULT_ROLE = "viewer";
          PAPIRO_OIDC_ADMIN_GROUP = "admin";
          TZ = config.time.timeZone;
        };

        serviceConfig = {
          Type = "simple";
          ExecStart = lib.getExe nur.papiro;
          EnvironmentFile = [
            config.sops.templates."papiro.env".path
            oidcGen.files.env.path
          ];

          DynamicUser = true;
          # /var/lib/papiro 在 btrbk 的 @varlib 里，自动跟着每日快照/备份。
          StateDirectory = [
            "papiro"
            "papiro/data"
            "papiro/consume"
          ];
          WorkingDirectory = stateDir;

          Restart = "on-failure";
          RestartSec = "5s";
          TimeoutStopSec = "30s";

          # Hardening（只需要回环 HTTP、出网调 DeepSeek、读写 StateDirectory）
          NoNewPrivileges = true;
          PrivateTmp = true;
          PrivateDevices = true;
          ProtectSystem = "strict";
          ProtectHome = true;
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

      services.nginx.virtualHosts.${domain} = {
        addSSL = true;
        useACMEHost = "lubui.com";

        # 不挂 authelia forward-auth：papiro 自己有登录/Token/MCP OAuth，
        # 套门禁会挡住 MCP 的 OAuth 回调与 Bearer token 客户端。
        locations = {
          # 前端静态文件 + SPA fallback；index.html 的 %ORIGIN% 换成公开地址。
          "/" = {
            root = webRoot;
            index = "index.html";
            tryFiles = "$uri $uri/ /index.html";
            extraConfig = ''
              add_header X-Content-Type-Options nosniff always;
              add_header X-Frame-Options SAMEORIGIN always;
              add_header Referrer-Policy same-origin always;
              sub_filter '%ORIGIN%' '${publicUrl}';
              sub_filter_types text/html;
              sub_filter_once off;
            '';
          };

          # 这些前缀交给 papiro 后端。
          "/api/" = papiroProxy;
          "/mcp" = papiroProxy;
          "/mcp/" = papiroProxy;
          "/oauth/" = papiroProxy;
          "/.well-known/" = papiroProxy;
          "/s/" = papiroProxy;
          "/b/" = papiroProxy;
        };
      };
    };
}
