{
  flake.nixosModules.nginx = {
    services.nginx = {
      enable = true;
      clientMaxBodySize = "1G";
      recommendedProxySettings = true;
      recommendedGzipSettings = true;
      recommendedOptimisation = true;
      recommendedTlsSettings = true;
      # recommendedBrotliSettings = true;
      appendHttpConfig = ''
        # http->https
        error_page 497 =307 https://$host:$server_port$request_uri;

        # 局域网白名单。目前没有地方用到 $whitelist；要在鉴权层做同样的事，
        # 用 authelia 的 access_control: { networks = [...]; policy = "bypass"; }
        geo $whitelist {
          default 0;
          192.168.2.0/24 1;
        }
      '';

      # ── 可疑请求的 access log（带耗时）────────────────────────────────
      #
      # 默认的 /var/log/nginx/access.log 来自 nginx 编译期 --http-log-path，在
      # http 级既换不掉也改不了它的格式（同路径再写一条会一行请求记两遍；
      # `access_log off` 会把同级条目一起取消；`log_format combined` 也不能
      # 重定义）。要想全量记耗时只能逐 vhost 写 server 级 access_log，42 个
      # vhost 不值得。
      #
      # 所以这里只多记一份“可疑请求”：4xx/5xx，或 $request_time ≥ 1s。默认日志
      # 的格式/体积/combined 兼容性都不变；实测 4xx/5xx 约占请求的 4%
      # （1.6M 行 / 2 天），压缩后几乎看不出来。
      #
      # 起因：2026-12-07T17:27:34Z 丢了一个 nixbot webhook，nginx 只留下
      # `POST /webhooks/github 499 0`，从那一行分不清卡在 nginx 还是上游，而
      # nixbot 侧什么都没记。字段判读（webhook 那种 rt≈10s 的场景）：
      #   rt≈10s 且 uct/uht/urt 全为 `-`  → 根本没转发给上游（卡在 nginx 侧）
      #   uct `-`                          → 连不上 upstream
      #   uct 有值而 uht `-`               → 上游连上了但没回响应头（应用侧）
      #   rt 大而 urt 小                    → 时间花在客户端那一侧
      #
      # 必须放在 commonHttpConfig：它在生成的 http 块里位于所有 server 之前
      # （log_format / map 要先于引用它们的 vhost）。格式前缀和 combined 一致，
      # 额外字段插在中间，referer/UA 仍在行尾。
      # 轮转沿用 logrotate 的 /var/log/nginx/*.log（和 access.log 同策略）。
      commonHttpConfig = ''
        log_format timing '$remote_addr - $remote_user [$time_local] "$request" '
                          '$status $body_bytes_sent '
                          'rt=$request_time '
                          'uct=$upstream_connect_time '
                          'uht=$upstream_header_time '
                          'urt=$upstream_response_time '
                          'us=$upstream_status '
                          '"$http_referer" "$http_user_agent"';

        map "$status:$request_time" $log_timing_suspect {
          default          0;
          ~^[45]           1;  # 4xx / 5xx
          ~:[1-9][0-9]*\.  1;  # $request_time ≥ 1s
        }

        # `if=` 是条件日志：默认 access_log 照旧，这条只多写可疑的。
        access_log /var/log/nginx/suspect.log timing if=$log_timing_suspect;
      '';

      defaultSSLListenPort = 8443;
      virtualHosts = {
        # telegraf 的 nginx 输入（modules/services/monitoring/telegraf.nix）靠
        # ngx_http_stub_status_module 读连接数/请求数。单独开一个只监听回环的 vhost，
        # 不走 80/8443 上的对外站点，也就不需要 allow/deny 兜底。
        # 端口用 9113（nginx-prometheus-exporter 的老习惯），本机没有别的服务占它。
        nginx-status = {
          listen = [
            {
              addr = "127.0.0.1";
              port = 9113;
            }
          ];
          locations."/nginx_status" = {
            extraConfig = ''
              stub_status;
              access_log off;
            '';
          };
        };
        "_" = {
          addSSL = true;
          useACMEHost = "lubui.com";
          locations."/".return = 404;
        };
      };
    };
  };
}
