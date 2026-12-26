{
  flake.nixosModules.dashy =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      # —— 图标本地化 ——
      # Dashy 的 `icon` 只是丢给浏览器的一个 URL：它自己既不下发也不缓存图标，
      # 每次刷新（新设备、清过缓存时最明显）都要跨域去原站点抓。之前这些图标散落
      # 在 jsdelivr、esphome.io、kno.wled.ge、sing-box 官网等站点上，实测单张从
      # TLS 握手到收完要 1~3.5s（esphome.io 3.5s、kno.wled.ge 2.9s、sing-box
      # 2.2s、doc.oplist.org 1.0s），是首屏最慢的一块。
      #
      # 现在改成构建时各抓一次、随 dashy 包输出到 /item-icons/，由 home.lubui.com
      # 同源提供。图标清单（key -> 上游 URL + hash）在同目录的 icons.json 里；
      # 上游换了图就跑 ./update-icons.sh 重新生成 hash，否则构建会报 hash 不匹配。
      iconSpecs = builtins.fromJSON (builtins.readFile ./icons.json);

      icons = lib.mapAttrs (
        name: spec:
        pkgs.fetchurl {
          name = baseNameOf spec.url;
          inherit (spec) url hash;
        }
      ) iconSpecs;

      # 文件名里带内容 hash：图标一换，URL 就变，浏览器不会复用旧图，nginx 那边
      # 也就可以放心发长期缓存头。摘要直接取自 icons.json 里的 SRI hash（只删掉
      # base64 里不适合进文件名的字符），这样文件名不依赖 derivation，conf.yml
      # 才能用 builtins.toFile 生成。
      shortHash =
        hash:
        lib.substring 0 10 (
          lib.replaceStrings [ "+" "/" "=" ] [ "" "" "" ] (lib.removePrefix "sha256-" hash)
        );

      extOf = url: lib.last (lib.splitString "." (baseNameOf url));

      iconFiles = lib.mapAttrs (name: spec: "${name}-${shortHash spec.hash}.${extOf spec.url}") iconSpecs;

      # Dashy 4.9 的 `icon = "foo.svg"` 会被拼成 `//./item-icons/foo.svg`
      # （localPath 默认 `./item-icons`，前面又补了一个 `/`），主机名成了 `.`，
      # 图标直接坏掉。写同源的绝对 URL 绕开这个 bug：一样是同源请求、走缓存。
      localIcon = name: "https://home.lubui.com:8443/item-icons/${iconFiles.${name}}";

      dashy = pkgs.callPackage (
        {
          runCommand,
          yq-go,
          dashy-ui,
          settings ? { },
        }:
        if settings == { } && icons == { } then
          dashy-ui
        else
          runCommand "dashy-ui-modified"
            {
              inherit (dashy-ui) pname version meta;
              src = dashy-ui;
              nativeBuildInputs = [ yq-go ];
            }
            ''
              cp -r $src $out
              chmod +w $out
              ${lib.optionalString (settings != { }) ''
                rm -rf $out/conf.yml
                yq --output-format yml '${builtins.toFile "conf.json" "${builtins.toJSON settings}"}' >$out/conf.yml
              ''}
              mkdir -p $out/item-icons
              chmod +w $out/item-icons
              ${lib.concatStrings (
                lib.mapAttrsToList (name: spec: ''
                  cp ${icons.${name}} $out/item-icons/${iconFiles.${name}}
                  chmod +w $out/item-icons/${iconFiles.${name}}
                '') iconSpecs
              )}
            ''
      ) { };

      # 本机服务的条目：只有这台机器上真的部署了这个服务才出现。关掉某个服务
      # 的 `enable` 之后，dashboard 上不会留下一条指向不存在服务的死链。
      ifEnabled = enable: entry: lib.optionals enable [ entry ];

      # 少数模块没有 `enable` 开关（被 import 就等于部署），就退一步看它声明的
      # systemd 服务 / podman 容器 / nginx vhost 在不在：模块没被 import 时为
      # false，效果和 enable 一样。
      #
      # 另有几个条目是不在本仓库托管的外部服务（gotify、WLED 等，跑在
      # 别的设备上），nix 无从判断，条目恒定存在。
      always = entry: [ entry ];
    in
    {
      services.dashy = {
        enable = true;
        package = dashy;
        settings = {
          appConfig = {
            defaultOpeningMethod = "newtab";
            enableServiceWorker = true;
            language = "zh-CN";
            theme = "catppuccin";
          };
          pageInfo = {
            description = "我的家庭服务器";
            navLinks = [
              {
                path = "/";
                target = "sametab";
                title = "Home";
              }
              {
                path = "https://github.com/urie96";
                title = "GitHub";
              }
            ];
            title = "Dashy";
          };
          sections = [
            {
              appConfig = {
                enableFontAwesome = false;
              };
              displayData = {
                collapsed = false;
                cols = 2;
                itemSize = "large";
              };
              items = lib.flatten [
                # —— 媒体 ——
                (ifEnabled config.services.immich.enable {
                  description = "照片管理";
                  icon = localIcon "immich";
                  title = "Immich";
                  url = "https://immich.lubui.com:8443";
                })
                (ifEnabled config.services.jellyfin.enable {
                  title = "Jellyfin";
                  description = "媒体服务器";
                  # jellyfin 的 web 图标是带 hash 的文件名（/web/touchicon.<hash>.png），
                  # 每次升级都会变，所以用图标集里那张固定的。
                  icon = localIcon "jellyfin";
                  url = "https://jellyfin.lubui.com:8443";
                })
                (ifEnabled config.services.navidrome.enable {
                  description = "音乐服务";
                  icon = localIcon "navidrome";
                  title = "Navidrome";
                  url = "https://music.lubui.com:8443";
                })
                (ifEnabled (config.systemd.services ? music-tag-web) {
                  description = "音乐标签刮削与编辑";
                  # 前端没有 favicon（只有 index.html），拿图标集里的固定图标。
                  icon = localIcon "music-tag-web";
                  title = "Music Tag Web";
                  url = "https://tag.lubui.com:8443";
                })
                (ifEnabled config.services.music-assistant.enable {
                  title = "Music Assistant";
                  description = "音乐串流助手";
                  icon = localIcon "music-assistant";
                  url = "https://mass.lubui.com:8443";
                })
                (ifEnabled config.services.snapserver.enable {
                  title = "Snapcast";
                  description = "音频多端同步";
                  icon = localIcon "snapcast";
                  url = "https://snap.lubui.com:8443";
                })
                (ifEnabled config.services.audiobookshelf.enable {
                  title = "Audiobookshelf";
                  description = "有声书与播客";
                  icon = localIcon "audiobookshelf";
                  url = "https://audiobook.lubui.com:8443";
                })
                (ifEnabled config.services.calibre-web.enable {
                  title = "Calibre-Web";
                  description = "电子书库";
                  icon = localIcon "calibre-web";
                  url = "https://calibre.lubui.com:8443";
                })
                (ifEnabled config.services.bookorbit.enable {
                  title = "BookOrbit";
                  description = "电子书 / PDF / 漫画 / 有声书库";
                  icon = localIcon "bookorbit";
                  url = "https://bookorbit.lubui.com:8443";
                })
                (ifEnabled (config.systemd.services ? ownfoil) {
                  title = "Ownfoil";
                  description = "Switch 游戏库与商店";
                  icon = localIcon "ownfoil";
                  url = "https://ownfoil.lubui.com:8443";
                })
                (ifEnabled (config.systemd.services ? openlist) {
                  description = "多网盘挂载文件列表";
                  icon = localIcon "openlist";
                  title = "OpenList";
                  url = "https://openlist.lubui.com:8443";
                })
                (ifEnabled config.services.aria2.enable {
                  description = "下载器（AriaNg）";
                  icon = localIcon "aria2";
                  title = "Aria2";
                  # 带 secret 的 302 跳转（见 modules/services/aria2.nix）：第一次打开就把
                  # RPC 设置写进浏览器，之后照常访问根路径也行。
                  url = "https://aria.lubui.com:8443/rpc-set";
                })
                (ifEnabled (config.systemd.services ? yt-dlp-web-ui) {
                  description = "yt-dlp 下载队列与订阅";
                  icon = localIcon "yt-dlp";
                  title = "yt-dlp Web UI";
                  url = "https://ytdlp.lubui.com:8443";
                })

                # —— 阅读与笔记 ——
                (ifEnabled config.services.freshrss.enable {
                  description = "信息流聚合";
                  icon = localIcon "freshrss";
                  title = "FreshRSS";
                  url = "https://rss.lubui.com:8443";
                })
                (ifEnabled config.services.memos.enable {
                  title = "Memos";
                  description = "碎片笔记";
                  icon = localIcon "memos";
                  url = "https://memos.lubui.com:8443";
                })
                (ifEnabled config.services.paperless.enable {
                  title = "Paperless-ngx";
                  description = "文档扫描归档";
                  icon = localIcon "paperless-ngx";
                  url = "https://paperless.lubui.com:8443";
                })
                (ifEnabled (config.systemd.services ? papiro) {
                  title = "Papiro";
                  description = "轻量文档扫描归档";
                  icon = localIcon "papiro";
                  url = "https://papiro.lubui.com:8443";
                })
                (always {
                  title = "Code Notes";
                  description = "我的笔记";
                  # 站点自己的 favicon（来自 code-notes-vitepress 仓库）
                  icon = localIcon "code-notes";
                  url = "https://lubui.com";
                })
                (ifEnabled (config.systemd.services ? hackbook) {
                  title = "HackBook";
                  description = "程序员专栏";
                  # 站点没有可用的 svg 图标，借 hacker-news 的
                  icon = localIcon "hackbook";
                  url = "https://book.lubui.com:8443";
                })
                (ifEnabled (config.services.nginx.virtualHosts ? "huyue-src.lubui.com") {
                  title = "Love Yue";
                  description = "在一起纪念";
                  # 站点自己的 favicon（来自 Love 仓库）
                  icon = localIcon "love-yue";
                  url = "https://huyue-src.lubui.com:8443/";
                })
                (ifEnabled (config.services.nginx.virtualHosts ? "interval.lubui.com") {
                  title = "Interval";
                  description = "间隔计时器";
                  icon = localIcon "interval";
                  url = "https://interval.lubui.com:8443";
                })

                # —— 智能家居 ——
                (ifEnabled config.services.home-assistant.enable {
                  title = "Home Assistant";
                  description = "智能家居自动化平台";
                  icon = localIcon "home-assistant";
                  url = "https://hass.lubui.com:8443";
                })
                (ifEnabled (config.virtualisation.oci-containers.containers ? esphome) {
                  title = "ESPHome";
                  description = "ESP 固件编译";
                  icon = localIcon "esphome";
                  url = "https://esphome.lubui.com:8443";
                })
                (always {
                  title = "WLED";
                  description = "智能 LED 灯效";
                  icon = localIcon "wled";
                  url = "https://wled.lubui.com:8443";
                })

                # —— 开发与自动化 ——
                (ifEnabled config.services.gitea.enable {
                  title = "Gitea";
                  description = "自建 Git 服务";
                  icon = localIcon "gitea";
                  url = "https://git.lubui.com:8443";
                })
                (ifEnabled config.services.n8n.enable {
                  title = "n8n";
                  description = "工作流自动化";
                  icon = localIcon "n8n";
                  url = "https://n8n.lubui.com:8443";
                })
                (ifEnabled config.services.umami.enable {
                  title = "Umami";
                  description = "网站流量与行为分析";
                  icon = localIcon "umami";
                  url = "https://umami.lubui.com:8443";
                })

                # —— 网络与代理 ——
                (ifEnabled config.services.sing-box.enable {
                  title = "SingBox";
                  description = "网络代理";
                  icon = localIcon "sing-box";
                  url = "https://singbox.lubui.com:8443/redirect";
                })
                (ifEnabled config.services.pairdrop.enable {
                  title = "PairDrop";
                  description = "局域网文件传输";
                  icon = localIcon "pairdrop";
                  url = "https://pairdrop.lubui.com:8443";
                })

                # —— 账号与监控 ——
                (ifEnabled config.services.vaultwarden.enable {
                  description = "密码管理";
                  icon = localIcon "vaultwarden";
                  title = "Vaultwarden";
                  url = "https://pw.lubui.com:8443";
                })
                (ifEnabled config.services.radicale.enable {
                  title = "Radicale";
                  description = "任务、日历与联系人";
                  icon = localIcon "radicale";
                  url = "https://caldav.lubui.com:8443";
                })
                (ifEnabled config.services.ntfy-sh.enable {
                  title = "ntfy";
                  description = "手机与浏览器推送";
                  icon = localIcon "ntfy";
                  url = "https://ntfy.lubui.com:8443";
                })
                (ifEnabled config.services.uptime-kuma.enable {
                  description = "服务可用性监控";
                  icon = localIcon "uptime-kuma";
                  title = "Uptime Kuma";
                  url = "https://uptime.lubui.com:8443";
                })
                (ifEnabled config.services.grafana.enable {
                  title = "Grafana";
                  description = "指标监控面板";
                  # 站点在 authelia 后面，未登录时 favicon 会被重定向走
                  icon = localIcon "grafana";
                  url = "https://grafana.lubui.com:8443";
                })
                (ifEnabled config.services.lldap.enable {
                  title = "LLDAP";
                  description = "统一账号目录";
                  icon = localIcon "lldap";
                  url = "https://lldap.lubui.com:8443";
                })
                (ifEnabled config.services.authelia.instances.main.enable {
                  title = "Authelia";
                  description = "单点登录门户";
                  icon = localIcon "authelia";
                  url = "https://auth.lubui.com:8443";
                })
              ];
              name = "Home Services";
            }
          ];
        };
      };

      services.nginx.virtualHosts."home.lubui.com" = {
        addSSL = true;
        useACMEHost = "lubui.com";

        locations."/" = {
          root = config.services.dashy.finalDrv;
          tryFiles = "$uri $uri/ /index.html";
        };

        # 图标文件名里已经带内容 hash，可以放心发长期缓存，刷新完全不回源。
        locations."/item-icons/" = {
          root = config.services.dashy.finalDrv;
          extraConfig = "expires max;";
        };
      };
    };
}
