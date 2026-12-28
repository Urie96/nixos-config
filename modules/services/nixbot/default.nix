{ self, ... }:
{
  flake.nixosModules.nixbot =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      imports = [
        self.inputs.nixbot.nixosModules.nixbot
        # GitHub 不会自动重投失败的 webhook delivery（只保留 3 天，且要手动点）。
        # nixbot 自己在运行期不补投（只有启动时跑一次 reconcile，还只覆盖默认分支
        # head + open PR head），upstream 的 webhooks.py 也明说 500 之后就指望
        # 「the GitHub App redelivers」。这个模块就是那层兜底，凭据复用下面的
        # services.nixbot.github（同一个 App）。
        self.nixosModules.nixbot-webhook-redeliver
      ];

      # GitHub App 凭据由 clan vars 声明，再经 sops 部署到机器：
      #   nixbot-github/app-secret-key  GitHub App 设置页生成的私钥（PEM 原样保存）
      #   nixbot-github/oauth-secret    GitHub App 的 OAuth client secret
      #   nixbot-github/webhook-secret  GitHub App 的 Webhook secret（两边填同一个值）
      #
      # 首次生成：clan vars generate home-server -g nixbot-github
      # 轮换：clan vars set home-server nixbot-github/app-secret-key
      #   （粘贴新值后再 clan vars generate home-server -g nixbot-github）
      clan.core.vars.generators.nixbot-github = {
        prompts.app-secret-key = {
          description = "GitHub App 私钥（PEM），在 GitHub App 设置页生成后粘贴";
          type = "multiline";
          persist = true;
        };
        prompts.oauth-secret = {
          description = "GitHub App 的 OAuth client secret";
          type = "hidden";
          persist = true;
        };
        prompts.webhook-secret = {
          description = "GitHub App 的 Webhook secret，需与 GitHub App 设置页填写的一致";
          type = "hidden";
          persist = true;
        };
        # persist 会自动创建 files.<name>，这里只补 restartUnits：
        # secret 轮换后由 sops-nix 重启 nixbot 重新消费。
        files.app-secret-key.restartUnits = [ "nixbot.service" ];
        files.oauth-secret.restartUnits = [ "nixbot.service" ];
        files.webhook-secret.restartUnits = [ "nixbot.service" ];
      };

      # nixbot effects secrets JSON：把共享部署私钥（clan.core.vars.generators.nixbot-deploy，
      # 声明在 modules/common/nixbot-deploy-target.nix）包成 nixbot 要求的格式：
      #   { "<secretsMap 里的名字>": { "data": { ... } } }
      # 这是 per-machine 生成器（只有 home-server 声明它），所以私钥只会作为 sops
      # secret 落到 home-server 的 /run/secrets 下，其他机器拿不到。
      #
      # 同一个生成器还多导出一份裸私钥 `id_ed25519`，owner 设成主用户：
      # 这样 urie 在 home-server 上可以直接 `ssh root@<机器>`（各机器 root 的
      # authorized_keys 里都有这把 key 的公钥，见 nixbot-deploy-target）。
      # 它在 modules/machines/home-server.nix 里作为最后一个 IdentityFile，直接指向
      # 下面这个 /run/secrets 路径。
      #
      # 轮换：删掉 vars/shared/nixbot-deploy 整个目录后重新
      #   clan vars generate home-server -g nixbot-deploy
      #   clan vars generate home-server -g nixbot-deploy-secrets
      clan.core.vars.generators.nixbot-deploy-secrets = {
        dependencies = [ "nixbot-deploy" ];
        files."effects-secrets.json".restartUnits = [ "nixbot.service" ];
        files."id_ed25519" = {
          owner = config.my.mainUser.name;
          group = "users";
        };
        runtimeInputs = [
          pkgs.jq
          pkgs.coreutils
        ];
        script = ''
          jq -n --rawfile privateKey "$in/nixbot-deploy/private-key" \
            '{ "deploy-ssh": { data: { privateKey: $privateKey } } }' \
            > "$out/effects-secrets.json"
          cp "$in/nixbot-deploy/private-key" "$out/id_ed25519"
        '';
      };

      services.nixbot = {
        enable = true;

        # nixbot 的 nix-eval-jobs 包装默认把 nixpkgs 的 nix-eval-jobs 2.36.0
        # 与它钉死的 nixComponents 2.35 拼在一起，而 2.36.0 源码需要 2.36 的
        # 头文件（nix/store/derivation/full-inputs.hh）。直接用 nixpkgs 里
        # 配对好的版本。
        packages.nix-eval-jobs = pkgs.nix-eval-jobs;

        # domain 在这个模块里被当成「对外 base URL」用（OAuth 的 redirect_uri、
        # webhook URL、same_origin 校验都取它），而本机 nginx 的 SSL 监听是
        # 8443，所以对外 URL 必须带端口。
        domain = "nixbot.lubui.com:8443";
        # 让 baseUrl 变成 https://，同时 cookie 才会带 Secure。
        useHTTPS = true;
        # 不能用模块自带的 nginx 生成 vhost：它把 domain 原样当作
        # virtualHosts 的 key / server_name，而 nginx 在匹配 server_name 之前
        # 会把 Host 头和已配置名字里的端口都剥掉（只有 ListenStream 用端口），
        # 于是 server_name "nixbot.lubui.com:8443" 永远匹配不到，请求会落到
        # 默认 vhost。所以 vhost 在下面手写（纯域名 + lubui.com 的 ACME 证书），
        # 代价是 nixbot 改为监听 127.0.0.1:8010 而不是 unix socket。
        nginx.enable = false;
        port = 8010;
        # Users in this list are allowed to trigger builds and change settings.
        # Entries are provider-qualified: "github:<login>", "gitea:<login>",
        # "oidc:<issuer>:<username>".
        admins = [ "github:Urie96" ];

        # 本仓库的 onPush / onSchedule effect 能拿到的 secrets。modules/ci.nix 里
        # `secretsMap.ssh = "deploy-ssh"` 就是从这个 JSON 的 data 里按名字取的。
        effects.perRepoSecretFiles = {
          "github:Urie96/nixos-config" =
            config.clan.core.vars.generators.nixbot-deploy-secrets.files."effects-secrets.json".path;
        };

        # 拉取式部署的清单目录（modules/ci.nix 里的 mkPull effect）。effect 跑在
        # bwrap 沙箱里，宿主目录只能通过 mountables 进去；readOnly = false 才能写，
        # condition 限定只有默认分支的 effect 能拿到。宿主目录本身由下面的 tmpfiles
        # 创建，并在 nixbot.service 的 ReadWritePaths 里放开
        # （ProtectSystem = strict）。
        #
        # 刻意不放 nixbot 的 HOME（/var/lib/nixbot）里：那个目录是 0700，nginx
        # （user nginx）无法穿过它，静态发文件时会直接 403 Permission denied。
        # 这里用独立的 /var/lib/desired-state（0755），nginx 能读。
        effects.mountables.desired-state = {
          source = "/var/lib/desired-state";
          readOnly = false;
          condition = "isDefaultBranch";
        };

        github = {
          enable = true;
          appId = 5529037;
          oauthId = "Iv23liQKamz0u9MaIy8U"; # OAuth client id
          # 私钥、webhook secret、OAuth secret 都是 clan vars 声明并加密存放的，
          # path 最终指向 sops-nix 的 /run/secrets/...，由 nixbot 的 LoadCredential 读取。
          appSecretKeyFile = config.clan.core.vars.generators.nixbot-github.files.app-secret-key.path;
          webhookSecretFile = config.clan.core.vars.generators.nixbot-github.files.webhook-secret.path;
          oauthSecretFile = config.clan.core.vars.generators.nixbot-github.files.oauth-secret.path;
          # All repositories with this topic will be built.
          topic = "nixbot-lubui";
        };

        # Gitea example.
        # gitea = {
        #   enable = true;
        #   instanceUrl = "https://git.clan.lol";
        #   tokenFile = "/var/lib/secrets/gitea-token";
        #   oauthId = "aaaaaaaaaaaaaaaaaaaa";
        #   oauthSecretFile = "/var/lib/secrets/gitea-oauth-secret";
        #   topic = "build-with-buildbot";
        # };

        buildSystems = [
          "x86_64-linux"
          "aarch64-linux"
          "aarch64-darwin"
        ];

        # 并发构建上限（默认 = CPU 核数 = 16）。这台机的根盘是 DRAM-less 的
        # Kingston NV2，十几个 nix build 同时解 cargo vendor / pnpm store
        # 会把写带宽写满，叠上 btrfs 元数据紧张时整机会卡在
        # btrfs_reserve_metadata_bytes（详见 modules/machines/home-server.nix）。
        # 4 个并发已足够跑满这些 Rust/Node 构建的编译并行度。
        buildConcurrency = 4;

        # Optional nix-eval-jobs settings.
        evalWorkerCount = 2; # limit the number of concurrent evaluation workers
        evalMaxMemorySize = 4096; # per-worker memory limit in MiB

        # By default only default branches build. Additional branches:
        # branches = {
        #   releaseBranches.matchGlob = "release-*";
        # };

        # Generic OIDC login example.
        # oidc = {
        #   enable = true;
        #   name = "Provider Name";
        #   discoveryUrl = "https://id.thalheim.io/.well-known/openid-configuration";
        #   clientId = "aaaaaaaaaaaaaaaaaaaa";
        #   clientSecretFile = "/var/lib/secrets/oidc-secret";
        # };

        # Allow unauthenticated users to cancel and restart builds, e.g.
        # behind a VPN where network access implies trust.
        # allowUnauthenticatedControl = true;

        # Trust a username header set by an authenticating reverse proxy.
        # The proxy MUST set or strip this header on every request. Users
        # appear as "proxy:<name>", e.g. admins = [ "proxy:alice" ];
        # proxyAuthHeader = "X-Remote-User";

        # Local PostgreSQL over the unix socket is provisioned by default.
        # Remote database instead:
        # database.createLocally = false;
        # database.urlFile = "/var/lib/secrets/db-url"; # postgresql://user:pass@host/db

        # Request a TLS certificate for the nginx virtual host (recommended).
        # nginx.enableACME = true;
      };

      # 防止自己中断自己
      systemd.services.nixbot.restartIfChanged = false;

      # nixbot 是全量记带耗时的 access log（不走全局那份“只记可疑”的
      # suspect.log）：webhook 丢了就是丢了，GitHub 不重投，所以这里每一行都
      # 留痕。格式 `timing` 定义在 modules/services/nginx.nix 的
      # commonHttpConfig（本机要么同时启用 nginx 模块，要么这个 vhost 也不存在）。
      #
      # 2026-12-07T17:27:34Z 那次丢的就是 main push 的 webhook（delivery
      # 770dd0ac…）：nginx 只有一行 `POST /webhooks/github 499 0`，nixbot 侧
      # 连 access log 都没有。有这个文件就能直接区分：
      #   rt  ≈ 10s + upstream 字段为 `-`   → 没转发给上游（nginx 侧卡住）
      #   uct -                             → 连不上 127.0.0.1:8010
      #   uht -（uct 有值）                 → 上游连上了但没回响应头
      #   urt 很小但 rt 很大                 → 时间花在读取客户端/发送响应上
      services.nginx.virtualHosts."nixbot.lubui.com" = {
        addSSL = true;
        useACMEHost = "lubui.com";

        # 保留默认格式的全局 access.log（行为不变），另外多写一份带计时的。
        # server 级 access_log 会覆盖从 http 继承来的那几条（包括全局的
        # suspect.log），所以这里把需要的那两条显式写全。
        # 轮转由 nginx 模块的 logrotate 规则（`/var/log/nginx/*.log`）覆盖。
        extraConfig = ''
          access_log /var/log/nginx/access.log;
          access_log /var/log/nginx/nixbot.access.log timing;
        '';

        locations."/" = {
          proxyPass = "http://127.0.0.1:${toString config.services.nixbot.port}";
          extraConfig = ''
            # GitHub webhook 载荷上限 25 MB，nginx 默认 1m。
            client_max_body_size 25m;
            proxy_connect_timeout 120s;
            proxy_send_timeout 120s;
            # 日志页走 SSE，长连接不能被读超时或缓冲掐断。
            proxy_read_timeout 3600s;
            proxy_buffering off;
          '';
        };
      };

      # ── 拉取式部署的清单（desired-state）──────────────────────────────
      #
      # effect 只能写 mountables 挂进来的目录；tmpfiles 负责创建它，
      # ReadWritePaths 负责在 ProtectSystem = strict 下放开写权限（列表选项，
      # 追加不会覆盖模块自己设的值）。
      systemd.tmpfiles.rules = [
        "d /var/lib/desired-state 0755 nixbot nixbot - -"
      ];

      systemd.services.nixbot.serviceConfig.ReadWritePaths = [
        "/var/lib/desired-state"
      ];

      # 挂在已有缓存 vhost（modules/services/harmonia.nix）上：三台拉取式机器
      # 本来就把它当 substituter 用，可达性是现成的。
      #
      # 一台机器一个文件，内容就是它的 store path（纯文本），客户端直接 curl：
      #   https://cache.lubui.com:8443/desired-state/<机器名>
      services.nginx.virtualHosts."cache.lubui.com".locations."/desired-state/" = {
        # alias 在 '/' 结尾的 location 里也必须以 '/' 结尾，否则 nginx 会拼错路径。
        alias = "/var/lib/desired-state/";
        extraConfig = ''
          default_type text/plain;
          autoindex off;
          add_header Cache-Control "no-store";
        '';
      };
    };

  # ── system-manager（devbox）──────────────────────────────────────────────
  # devbox 是 system-manager 的 x86_64-linux：没有 NixOS 的 nginx/ACME，也不是
  # 真 clan 机器（vars 靠假机器 + sops 手工投），所以这里只搬「服务本体」：
  #
  #   · nginx.enable = false → socket unit 直接监听 TCP 8010，没有反代（要上
  #     公网/要证书时再接 nginx 或内网网关）；
  #   · 数据库复用 devbox 已启的 postgres（services.postgresql 那份 nixpkgs 模块
  #     由 modules/common/nixos-upstream.nix 统一 import，gitea 也用它）；
  #   · forge 全部关着（github / gitea / gitlab 都不 enable）：接下来接公司
  #     GitLab，到时候开 gitlab.* 并改 domain，再补 gitlab 那几个 secret 的
  #     generator 声明（写法同本文件上面的 nixbot-github）。
  #
  # 接 forge 前先确认 cgroup 那层：这台机是 cgroup v1（/sys/fs/cgroup 下是
  # memory/cpu 等 controller 目录，没有 cgroup.controllers），而 nixbot 用
  # `Delegate = memory` + 往 leaf 写 memory.max 限制每个 evaluation 的内存
  # （nixosModules/nixbot.nix 的 serviceConfig）。v1 下 delegate 单个 controller
  # 拿不到预期效果，第一次跑 evaluation 时看一下 journal 再调。
  flake.sysModules.nixbot =
    { pkgs, ... }:
    {
      imports = [ self.inputs.nixbot.nixosModules.nixbot ];

      services.nixbot = {
        enable = true;

        # 和 nixosModules.nixbot 里同一条：nixbot 的包装默认把 nix-eval-jobs 2.36.0
        # 和 nixComponents 2.35 拼在一起（2.36 源码要 nix/store/derivation/full-inputs.hh，
        # 编译必挂）。devbox 走的是这个 sysModules 入口，所以这里也要覆盖成 nixpkgs
        # 里配对好的 pkgs.nix-eval-jobs（nixComponents 2.36.x）。
        packages.nix-eval-jobs = pkgs.nix-eval-jobs;

      # 没接 forge 时 domain 只进 baseUrl（OAuth redirect、webhook URL 都还不会
      # 用到）；浏览器的 same_origin 校验看的是 Sec-Fetch-Site / Origin，所以用
      # IP 或别的主机名打开 UI 也能用。devbox 的 /etc/hosts 里有
      # `127.0.0.1 devbox`，接 GitLab 时改成它对外的那个 URL。
      domain = "devbox";
      port = 8010;

      # 不用模块自带的 nginx vhost：这台没有 ACME、也没有别的 vhost 要和它
      # 共用 80/443（nginx.enable 默认是 true）。关掉后 socket unit 直接
      # ListenStream = 8010，baseUrl 退化成 http://devbox:8010/。
      nginx.enable = false;
      useHTTPS = false;

      # 本机能编 x86_64-linux；aarch64-darwin 派给 work-macbook（见
      # modules/system/nix-builders.nix 的 flake.sysModules.nix-builders-client-work）。
      # 刻意不写 aarch64-linux：devbox 没有这个架构的 builder，列进来只会让那些
      # job 报 platform mismatch（要的话先在 nix.buildMachines 里加一台）。
      buildSystems = [
        "x86_64-linux"
        "aarch64-darwin"
      ];

      # 56 核 / 109G 内存，但这台是日常开发机：不要把并发放满，否则 cargo /
      # pnpm 那些构建会把交互一起拖慢。
      buildConcurrency = 8;
      evalWorkerCount = 4;
      evalMaxMemorySize = 4096;

      # admins 留空：还没有登录来源（OAuth 一个都没接），控制类操作本来也
      # 没人能用。接 GitLab 时按 provider 写，例如 "gitlab:<用户名>"。
    };
  };
}
