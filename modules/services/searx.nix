{
  flake.nixosModules.searx =
    { config, pkgs, ... }:
    {
      clan.core.vars.generators.searx = {
        files.secret_key = { };
        runtimeInputs = with pkgs; [ openssl ];
        script = ''
          openssl rand -hex 32 >$out/secret_key
        '';
      };

      # 唯一消费方是 pi 的 web_search（不需要网页 UI），所以不用 SearXNG 自己的
      # botdetection，改成在 nginx 上做一层 Bearer token 校验：
      #
      #   pi（SEARXNG_API_KEY，来自 modules/features/api-keys.nix 的 clan 共享
      #   vars）--Authorization: Bearer <token>--> nginx --uwsgi--> searx
      #
      # 这么做的原因：botdetection 是按「像不像浏览器」判断的，pi 的 provider 只发
      # `Accept: application/json`，会被 `http_accept` 过滤器挡成 429「Too Many
      # Requests」（17 字节 body）；就算过了头检查，`ip_limit.API_WINDOW` 还会把
      # `format != html` 的请求限成 4 次/小时/IP。SearXNG 自己没有 API key 概念
      # （唯一的 `Authorization` 用途是 /metrics 的密码），所以豁免只能在反代上做。
      #
      # 限流必须是 `limiter` 和 `public_instance` 一起关：searx/limiter.py 的
      # initialize() 是 `if not (limiter or public_instance): return`，只关 limiter
      # 的话 public_instance 会把 limiter 强制装回来，并强制 link_token = true。
      #
      # token 用 sops 模板渲染成 nginx 的 map：`include` 只能在启动时读文件，
      # 而 `if ($http_authorization != "Bearer <token>")` 需要字面量。
      #
      # 权限必须是 root:nginx 0440：nixpkgs 的 nginx unit 是 `User=nginx`
      # （master 也不是 root，靠 `CAP_NET_BIND_SERVICE` 绑 80/443），而且
      # `nginx-pre-start` 的 `nginx -t` 也以 nginx 身份跑，root:0400 会直接
      # `open() ... failed (13: Permission denied)` 把服务挡在启动阶段。
      sops.templates."searx-nginx-auth.conf" = {
        content = ''
          map $http_authorization $searx_authorized {
            default 0;
            "Bearer ${config.sops.placeholder."vars/shared/searxng-api-key/key"}" 1;
          }
        '';
        owner = "root";
        group = "nginx";
        mode = "0440";
      };

      services.searx = {
        enable = true;
        redisCreateLocally = true;

        # UWSGI configuration
        configureUwsgi = true;

        uwsgiConfig = {
          socket = "/run/searx/searx.sock";
          # 不配 `http`：认证在 nginx 上，留一个 0.0.0.0 的 http 口等于一条
          # 绕过 token 的直连路径（之前 `http = ":8888"` 就是听在 0.0.0.0，
          # 日志里的 192.168.1.7 正是从那儿进来的）。
          chmod-socket = "660";
        };

        # Searx configuration
        settings = {
          # Instance settings
          general = {
            debug = false;
            instance_name = "SearXNG Instance";
            donation_url = false;
            contact_url = false;
            privacypolicy_url = false;
            enable_metrics = false;
          };

          # User interface
          ui = {
            static_use_hash = true;
            default_locale = "en";
            query_in_title = true;
            infinite_scroll = false;
            center_alignment = true;
            default_theme = "simple";
            theme_args.simple_style = "auto";
            search_on_category_select = false;
            hotkeys = "vim";
          };

          # Search engine settings
          search = {
            safe_search = 2;
            # JSON API 输出（pi 的 web_search 用 format=json 请求）。
            # 默认只有 html，不开这里会 403 Forbidden。
            formats = [
              "html"
              "json"
            ];
            autocomplete_min = 2;
            autocomplete = "duckduckgo";
            ban_time_on_fail = 5;
            max_ban_time_on_fail = 120;
          };

          # Brave 的结果链接改成了相对地址 /go/v1/<加密token>，而 brave 引擎
          # （searx/engines/brave.py，url=result.get("url")）不会用 base_url 补全，
          # 最终被 _normalize_url_fields 补成 host 为空的 http:///go/v1/... 。
          # 就算补成 https://search.brave.com/go/v1/... 也只是个需要 session 的
          # 中转页，取不到真实目标，所以直接关掉 brave 系列引擎（按 name 覆盖默认配置）。
          engines = [
            {
              name = "brave";
              disabled = true;
            }
            {
              name = "brave.images";
              disabled = true;
            }
            {
              name = "brave.videos";
              disabled = true;
            }
            {
              name = "brave.news";
              disabled = true;
            }
          ];

          # Server configuration
          server = {
            base_url = "https://search.lubui.com:8443";
            port = 8443;
            bind_address = "127.0.0.1";
            secret_key = config.clan.core.vars.generators.searx.files.secret_key.path;
            # botdetection 关掉（原因见文件头的注释）：访问控制交给 nginx 的
            # Bearer token，不需要再按「像不像浏览器」挡机器人。
            limiter = false;
            public_instance = false;
            image_proxy = true;
            method = "GET";
          };

          # Outgoing requests
          outgoing = {
            request_timeout = 5.0;
            max_request_timeout = 15.0;
            pool_connections = 100;
            pool_maxsize = 15;
            enable_http2 = true;
          };

          # Enabled plugins
          enabled_plugins = [
            "Basic Calculator"
            "Hash plugin"
            "Tor check plugin"
            "Open Access DOI rewrite"
            "Hostnames plugin"
            "Unit converter plugin"
            "Tracker URL remover"
          ];
        };
      };

      # Systemd configuration
      # systemd.services.nginx.serviceConfig.ProtectHome = false;

      users.groups.searx.members = [ "nginx" ];

      # nginx 的 http 块：`map` 必须在 http 级别，用 sops 模板插值（见文件头）。
      #
      # `map_hash_bucket_size` 必不可少：map 的 key 是 `Bearer <64 位 hex>`（71
      # 字节），nginx 不按 key 长度自动扩 bucket，默认值会在启动时直接
      # `emerg: could not build map_hash, you should increase map_hash_bucket_size`。
      #
      # 必须用 nixpkgs 的 `mapHashBucketSize` 选项，不能写进 commonHttpConfig：
      # nginx 1.30 起该指令只能在**第一个 `map` 块之前**出现，而 commonHttpConfig
      # 被拼在模块自带的 `map $http_upgrade $connection_upgrade` 之后，会报
      # `"map_hash_bucket_size" directive is duplicate`。`mapHashBucketSize`
      # 的输出位置就在那个 map 之前。
      services.nginx.mapHashBucketSize = 128;
      services.nginx.commonHttpConfig = ''
        include ${config.sops.templates."searx-nginx-auth.conf".path};
      '';

      services.nginx.virtualHosts."search.lubui.com" = {
        addSSL = true;
        useACMEHost = "lubui.com";
        locations = {
          "/" = {
            extraConfig = ''
              # 没有正确 Bearer 一律 401：这台实例只给 pi 的 web_search 用，
              # 不提供网页 UI（浏览器不会发 Authorization）。
              # `if` + `return` 是 nginx 官方认可的用法，不会踩 "if is evil"。
              if ($searx_authorized != "1") {
                return 401;
              }

              uwsgi_pass unix:${config.services.searx.uwsgiConfig.socket};

              # 基础 CGI 变量（REQUEST_URI / REMOTE_ADDR / SERVER_NAME …）。
              include ${pkgs.nginx}/conf/uwsgi_params;

              # 保留真实客户端 IP，便于排查（botdetection 已关，现在只影响
              # searx 自己记录的请求来源）。
              uwsgi_param X-Forwarded-For $proxy_add_x_forwarded_for;
              uwsgi_param X-Real-IP $remote_addr;
              uwsgi_param X-Forwarded-Proto $scheme;
            '';
          };
        };
      };
    };
}
