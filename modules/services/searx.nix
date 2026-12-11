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

      services.searx = {
        enable = true;
        redisCreateLocally = true;

        # Rate limiting
        limiterSettings = {
          real_ip = {
            x_for = 1;
            ipv4_prefix = 32;
            ipv6_prefix = 56;
          };

          botdetection = {
            ip_limit = {
              filter_link_local = true;
              link_token = true;
            };
          };
        };

        # UWSGI configuration
        configureUwsgi = true;

        uwsgiConfig = {
          socket = "/run/searx/searx.sock";
          http = ":8888";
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

          # Server configuration
          server = {
            base_url = "https://search.lubui.com:8443";
            port = 8443;
            bind_address = "127.0.0.1";
            secret_key = config.clan.core.vars.generators.searx.files.secret_key.path;
            limiter = true;
            public_instance = true;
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

      services.nginx.virtualHosts."search.lubui.com" = {
        addSSL = true;
        useACMEHost = "lubui.com";
        locations = {
          "/" = {
            extraConfig = ''
              uwsgi_pass unix:${config.services.searx.uwsgiConfig.socket};

              # 基础 CGI 变量（REQUEST_URI / REMOTE_ADDR / SERVER_NAME …）。
              include ${pkgs.nginx}/conf/uwsgi_params;

              # limiterSettings.real_ip.x_for = 1 信任一跳 X-Forwarded-For。
              # 不传的话所有请求在 limiter 眼里都来自同一个地址、共用一份配额，
              # 非浏览器的 API 客户端很容易被 429 掉。
              uwsgi_param X-Forwarded-For $proxy_add_x_forwarded_for;
              uwsgi_param X-Real-IP $remote_addr;
              uwsgi_param X-Forwarded-Proto $scheme;
            '';
          };
        };
      };
    };
}
