{ lib, self, ... }:
let

  # work-common 同时被 nix-darwin（work-macbook）和 system-manager（devbox）的机器
  # import，所以它是**系统级**模块；pi 的 models.json 在 home-manager 那层，脚本要用的
  # pkgs 和路径在这里先算好再塞进 `hm`。
  work-common =
    { config, pkgs, ... }:
    let
      # ark-proxy（本机 LLM 代理）的地址。fish 的 shellInit 里也是这个端口，两处要一致。
      arkBaseUrl = "http://127.0.0.1:18222/v1";

      # models.json 的位置从 home-manager 的 configDir 取（默认 ~/.pi/agent），不写死。
      piAgentDir =
        config.home-manager.users.${config.my.mainUser.name}.programs.pi-coding-agent.configDir;

      # 生成逻辑在本目录（普通 bash + jq，能直接看、也能直接跑）：这里只把路径类的
      # 值钉成构建时的值，脚本自己也有默认值。
      piArkModels = pkgs.writeShellApplication {
        name = "pi-ark-models";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.curl
          pkgs.jq
        ];
        text = ''
          export PI_ARK_MODELS_OUT=${piAgentDir}/models.json
          export PI_ARK_MODELS_URL=${arkBaseUrl}/models
          export PI_ARK_MODELS_JQ=${./pi-ark-models.jq}
        ''
        + builtins.readFile ./pi-ark-models.sh;
      };
    in
    {
      # 个人身份是 modules/features/git.nix 里的 mkDefault，这里直接覆盖成公司身份
      # （原来是 wrappers.git.settings.user）。`hm` 是 home-manager 当前主用户配置的别名。
      hm = {
        programs.git.settings.user = {
          name = "yangrui.0";
          email = "yangrui.0@bytedance.com";
        };

        programs.fish.shellInit = ''
          set -gx WORK "1"

          # pnpm 装的 bytedcli 启动时会 merge 系统 CA（dist/utils/http/system_ca.js 的
          # ensureSystemCaCertificates → tls.getCACertificates('system')）。nixpkgs 的
          # openssl 把默认 CA 目录编译成 store 里不存在的 <openssl>/etc/ssl/certs，
          # 于是每条命令都往 stderr 打 "Cannot open directory … to load OpenSSL
          # certificates."。这个开关跳过那次 merge，warning 消失（Node 仍用自带根证书）。
          set -gx BYTEDCLI_DISABLE_SYSTEM_CA_MERGE 1

          if test -r "$HOME/.cache/ark-proxy/token"
              set -gx ARK_API_KEY (string trim < "$HOME/.cache/ark-proxy/token")
              set -gx ARK_BASE_URL http://127.0.0.1:18222/v1
          end
        '';

        # 同一个开关给非 shell 的消费方：HM 把 sessionVariables 写进
        # ~/.config/environment.d/10-home-manager.conf，由 systemd --user 在启动 /
        # daemon-reload 时读取（机制见 modules/home/home.nix 里 PATH 的注释）。
        # macOS 没有 systemd，这个文件不会被读，留着无害。
        systemd.user.sessionVariables.BYTEDCLI_DISABLE_SYSTEM_CA_MERGE = "1";

        # pi 是 home-manager 模块（modules/features/pi/default.nix），覆盖点在
        # hm.programs.pi-coding-agent。
        programs.pi-coding-agent = {
          settings = {
            defaultModel = lib.mkForce "deepseek-v4.1-flash-1214";
            defaultProvider = lib.mkForce "ark";
            enabledModels = [ "ark/*" ];
          };
          # providers.ark 的模型清单**不**写在这里：programs.pi-coding-agent.models 会落成
          # ~/.pi/agent/models.json 的只读软链，而 ep-* 端点会换，所以改成上面的激活
          # 脚本按 ark-proxy 的 /v1/models 现算。
        };

        # 手动重算 models.json 用（激活只在切换时跑一次）：`pi-ark-models`。
        home.packages = [ piArkModels ];

        # 必须排在 linkGeneration 之后：home.file 的软链和旧代清理都在那一步。
        # 末尾的 `|| true` 是第二层保险：激活脚本是 `set -eu`，这一步失败不该把整次
        # 切换（以及后面的 reloadSystemd）搞挂 —— 模型清单只是锦上添花。
        home.activation.piArkModels = {
          after = [ "linkGeneration" ];
          before = [ ];
          data = ''
            run ${piArkModels}/bin/pi-ark-models || true
          '';
        };
      };
    };

  # ── work-macbook 把自己的 IP 上报给 devbox ────────────────────────────────
  #
  # 场景：work-macbook 是 devbox 的 aarch64-darwin 远程 builder（见
  # modules/system/nix-builders.nix 的 flake.sysModules.nix-builders-client-work），
  # 而笔记本的 IP 会变（换网络/换办公室）。两台机都在公司内网，没有可用的内部
  # DNS / mDNS（实测跨网段组播不通、`work-macbook.local` 解析不到），所以让
  # **有 IP 的那一端（Mac）主动上报**：
  #
  #   Mac 上的 launchd 定时任务（5 分钟一次）用一把专用 key ssh 到 devbox 的 root，
  #   → devbox 的 /etc/ssh/authorized_keys.d/root 里这条 key 是 `restrict,command=…`
  #     强制命令，只能执行 `set-work-macbook-ip`；
  #   → 脚本读 sshd 设好的 `$SSH_CLIENT`（内核记录的连接源地址，客户端伪造不了），
  #     原地改写 devbox 的 /etc/hosts 里 `work-macbook` 那一行（顺带维护
  #     `bjev.bytedance.net` 那一行，见下面脚本里的注释）。
  #
  # 于是 `hostName = "work-macbook:2222"` 一直有效：nix daemon 每次连接才解析
  # 主机名，/etc/hosts 变了不需要重启 daemon。
  #
  # 为什么不用反向隧道：隧道要多一层 ssh（构建流量过两遍加密 + 一次中转），这个
  # 方案只有一条几分钟一次、几百字节的上报连接，builder 仍是 devbox 直连 Mac。
  # 为什么不用外网 DNS（dnspod）：两台机都在内网，内网地址没必要进公网 DNS。
  #
  # 唯一的人工前提：Mac 能连到 devbox 的 22 端口（`ssh root@10.37.107.28 true`）。
  # 公钥不用手工加：devbox 的 sshd 已经由 system-manager 接管
  # （modules/features/ssh/sshd.nix），下面把公钥声明进
  # `users.users.root.openssh.authorizedKeys`，模块会落成
  # /etc/ssh/authorized_keys.d/root（AuthorizedKeysFile 默认包含这个目录）。
  #
  # 这把 key 只有 work-macbook 用（私钥只投到这台 Mac），所以是 per-machine var：
  # `vars/per-machine/work-macbook/<名字>/`，recipient 也只有这台机 + admin，
  # devbox 拿不到私钥。生成：`clan vars generate work-macbook -g work-macbook-ip-push`。
  ipPushKeyName = "work-macbook-ip-push";

  # devbox 的地址写死：它是公司里固定 10.37.107.28 的开发机（gitea 的 ROOT_URL
  # 也是这个 IP）。会变的是 Mac 那端。登录用 root（那条 key 被强制命令限制成
  # 只能跑一个脚本），所以不需要 devbox 上有 NOPASSWD sudo。
  ipPushDevboxUser = "root";
  ipPushDevboxHost = "10.37.107.28";

  ipPushGenerator =
    { pkgs, ... }:
    {
      clan.core.vars.generators.${ipPushKeyName} = {
        files.key = { };
        files.pub.secret = false;
        files.pub.deploy = false;
        runtimeInputs = [ pkgs.openssh ];
        script = ''
          ssh-keygen -q -t ed25519 -N "" -C ${ipPushKeyName} -f "$out/key"
          mv "$out/key.pub" "$out/pub"
        '';
      };
    };

in
{
  # codex 只有 Home Manager 实现：系统侧 import 它就会挂到主用户的 HM 上
  # （见 modules/features/codex.nix），work-common 里只留配置差异。
  flake.darwinModules.work =
    {
      config,
      pkgs,
      ...
    }:
    let
      # 私钥路径：per-machine var，由 sops 投到 /run/secrets。
      keyPath = config.clan.core.vars.generators.${ipPushKeyName}.files.key.path;

      # sops 的 launchd daemon（org.nixos.sops-install-secrets）和这个 agent 是**并行**
      # 加载的：开机/切换时可能我们先跑、密钥还没落到 /run/secrets，那时 ssh 会报
      #   Warning: Identity file … not accessible: No such file or directory
      # 然后 publickey 认证失败。所以先等它（最多 60s），还没到就静默退出，5 分钟后
      # 下一轮再来，不往日志里刷失败。
      #
      # 另外远端是强制命令（authorized_keys 里的 `command=`），客户端给什么都会被替换，
      # 所以这里不传远端命令；也不能用 -N（「不执行远端命令」），那样强制命令不会跑，
      # 连接会一直挂到超时。
      pushScript = pkgs.writeShellScript "work-macbook-ip-push" ''
        set -eu
        key=${keyPath}
        i=0
        while [ ! -r "$key" ]; do
          if [ "$i" -ge 30 ]; then
            echo "$key 还不存在（sops 还没装好），等下一轮" >&2
            exit 0
          fi
          i=$((i + 1))
          sleep 2
        done
        # devbox 的主机公钥走 TOFU，记在 root 的 known_hosts（只第一次写）。
        exec /usr/bin/ssh -i "$key" -o IdentitiesOnly=yes -o BatchMode=yes \
          -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new \
          -o UserKnownHostsFile=/var/root/.ssh/known_hosts -o LogLevel=ERROR \
          ${ipPushDevboxUser}@${ipPushDevboxHost}
      '';
    in
    {
      imports = [
        self.darwinModules.codex
        work-common
        ipPushGenerator
      ];

      # 私钥由 clan vars 生成、sops 投到 /run/secrets（darwin 上也是这个路径），
      # 属主 root，下面的系统级 launchd daemon 正好以 root 跑，直接 -i 读它。
      # 这是 per-machine var（只有这台机是 recipient），路径直接从 generator 里取，
      # 不手写 `vars/per-machine/<机器>/…`。
      launchd.daemons.work-macbook-ip-push.serviceConfig = {
        ProgramArguments = [ (toString pushScript) ];
        StartInterval = 300;
        RunAtLoad = true;
        StandardErrorPath = "/var/log/work-macbook-ip-push.log";
        StandardOutPath = "/var/log/work-macbook-ip-push.log";
      };
    };

  flake.sysModules.work =
    {
      lib,
      pkgs,
      ...
    }:
    let
      # 非 secret 的 var：明文在仓库里，可以直接读。还没 generate 时跳过，别把 eval 打挂。
      pubFile = "${self}/vars/per-machine/work-macbook/${ipPushKeyName}/pub/value";
      pubExists = builtins.pathExists pubFile;
      pubKey = lib.optionalString pubExists (lib.trim (builtins.readFile pubFile));
    in
    {
      imports = [
        self.sysModules.codex
        work-common
      ];

      # 那把 key 的公钥（非 secret，明文在仓库里）：声明式落到
      # /etc/ssh/authorized_keys.d/root，并限制成只能跑一个强制命令。
      users.users.root.openssh.authorizedKeys.keys = lib.optional pubExists (
        "restrict,command=\"/run/current-system/sw/bin/set-work-macbook-ip\" " + pubKey
      );

      # 装进 /run/current-system/sw/bin（system-manager 的 profile），路径因此在
      # authorized_keys 里可以写死，activation 换代也不会失效。
      environment.systemPackages = [
        (pkgs.writeScriptBin "set-work-macbook-ip" ''
          #!${pkgs.runtimeShell}
          set -eu

          # sshd 给每个会话都设 SSH_CLIENT（"<ip> <port> <server-port>"），客户端
          # 改不了；这里以 root 执行、中间没有 sudo 清环境，所以直接读得到。
          ip=''${SSH_CLIENT%% *}
          case "$ip" in
            "" | *[!0-9.]*)
              echo "set-work-macbook-ip: unexpected SSH_CLIENT: ''${SSH_CLIENT:-<unset>}" >&2
              exit 1
              ;;
          esac

          # 原地改写（cat >），不要 mv：/etc/hosts 的 inode 和权限要保住。
          #
          # 这里维护两行，值都是这台 Mac 的 IP：
          #   work-macbook        devbox 的 nix daemon 连 Mac 上的 builder 用；
          #   bjev.bytedance.net  devbox 访问这个站点会被服务端按源 IP 拦，绕到 Mac
          #                       上 haproxy 的 8443 端口 TCP 透传出去
          #                       （modules/features/bjev-proxy.nix；入口端口定义在那边的
          #                       listenPort，两边要一致）。
          # 注意改的是 **devbox** 的 /etc/hosts；Mac 自己的 hosts 里不能加这一行，
          # 否则 Mac 上 haproxy 解析上游会绕回自己。
          tmp=$(mktemp)
          trap 'rm -f "$tmp"' EXIT
          ${pkgs.gnugrep}/bin/grep -v -E '[[:space:]](work-macbook|bjev\.bytedance\.net)([[:space:]]|$)' /etc/hosts > "$tmp" || true
          printf '%s work-macbook\n' "$ip" >> "$tmp"
          printf '%s bjev.bytedance.net\n' "$ip" >> "$tmp"

          if ${pkgs.diffutils}/bin/cmp -s "$tmp" /etc/hosts; then
            exit 0 # 没变就什么都不做，也不会刷新日志
          fi

          cat "$tmp" > /etc/hosts
          echo "work-macbook, bjev.bytedance.net -> $ip"
        '')
      ];
    };
}
