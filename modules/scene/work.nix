{ lib, self, ... }:
let

  work-common =
    {
      environment.variables = {
        WORK = "1";
      };

      # 个人身份是 modules/features/git.nix 里的 mkDefault，这里直接覆盖成公司身份
      # （原来是 wrappers.git.settings.user）。`hm` 是 home-manager 当前主用户配置的别名。
      hm = {
        programs.git.settings.user = {
          name = "yangrui.0";
          email = "yangrui.0@bytedance.com";
        };

        # pi 是 home-manager 模块（modules/features/pi/default.nix），覆盖点在
        # hm.programs.pi-coding-agent。
        programs.pi-coding-agent = {
          settings = {
            # scene 是「按机器用途覆盖 pi 默认值」的地方，modules/features/pi
            # 里那套 deepseek/deepseek-flash 是通用默认，这里用 mkForce 让 work 场景赢。
            defaultModel = lib.mkForce "ep-20261120164206-s7lsp";
            defaultProvider = lib.mkForce "ark";
            enabledModels = [ "ark/*" ];
          };
          models.providers.ark = {
            api = "openai-responses";
            apiKey = "$ARK_API_KEY";
            baseUrl = "https://ark-cn-beijing.bytedance.net/api/v3";
            models = [
              {
                id = "ep-20261120164206-s7lsp";
                name = "deepseek-flash";
                contextWindow = 1000000;
                input = [
                  "text"
                  "image"
                ];
                reasoning = true;
              }
              {
                contextWindow = 1000000;
                name = "gpt-6.2-sol";
                id = "ep-20261120145837-mv2p5";
                input = [
                  "text"
                  "image"
                ];
                reasoning = true;
              }
            ];
          };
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
  #   Mac 上的 launchd 定时任务（5 分钟一次）用一把专用 key ssh 到 devbox，
  #   → devbox 的 authorized_keys 里这条 key 是 `restrict,command=…` 强制命令，
  #     只能执行 `set-work-macbook-ip`；
  #   → 强制命令里把 sshd 设好的 `$SSH_CLIENT` 当参数传进去（客户端不可伪造）；
  #   → 脚本原地改写 devbox 的 /etc/hosts 里 `work-macbook` 那一行。
  #
  # 于是 `hostName = "work-macbook:2222"` 一直有效：nix daemon 每次连接才解析
  # 主机名，/etc/hosts 变了不需要重启 daemon。
  #
  # 为什么不用反向隧道：隧道要多一层 ssh（构建流量过两遍加密 + 一次中转），这个
  # 方案只有一条几分钟一次、几百字节的上报连接，builder 仍是 devbox 直连 Mac。
  # 为什么不用外网 DNS（dnspod）：两台机都在内网，内网地址没必要进公网 DNS。
  #
  # 前提（都要人工做一次）：
  #   · Mac 能连到 devbox 的 22 端口：`ssh yangrui.0@10.37.107.28 true`
  #   · devbox 上 yangrui.0 是 NOPASSWD sudo（目前是 `(ALL) NOPASSWD: ALL`）；
  #   · 首次生成 key 后把公钥追加到 devbox 的 ~/.ssh/authorized_keys
  #     （devbox 的 sshd 是宿主 Debian 管的，不在 system-manager 里），那一行是：
  #
  #       restrict,command="/usr/bin/sudo -n /run/current-system/sw/bin/set-work-macbook-ip $SSH_CLIENT" \
  #         ssh-ed25519 AAAA…<vars/shared/work-macbook-ip-push/pub/value> work-macbook-ip-push
  #
  #     为什么把 `$SSH_CLIENT` 当参数传：sshd 用 `sh -c "<forced command>"` 执行，
  #     所以由 sshd 展开（客户端改不了）；而 `sudo` 会清环境变量，脚本里直接读
  #     SSH_CLIENT 是拿不到的。
  #
  # 两个 class 各 import 一次（clan 要求 share = true 的 generator 元数据完全一致）。
  # 公钥 secret = false / deploy = false：不需要落盘，注册 authorized_keys 时直接
  # 读 vars/shared/<名字>/pub/value。
  ipPushKeyName = "work-macbook-ip-push";

  # devbox 的地址写死：它是公司里固定 10.37.107.28 的开发机（gitea 的 ROOT_URL
  # 也是这个 IP）。会变的是 Mac 那端。
  ipPushDevboxHost = "10.37.107.28";
  ipPushDevboxUser = "yangrui.0";

  ipPushGenerator =
    { pkgs, ... }:
    {
      clan.core.vars.generators.${ipPushKeyName} = {
        share = true;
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
    { config, ... }:
    {
      imports = [
        self.darwinModules.codex
        work-common
        ipPushGenerator
      ];

      # 私钥由 clan vars 生成、sops 投到 /run/secrets（darwin 上也是这个路径），
      # 属主 root，下面的系统级 launchd daemon 正好以 root 跑，直接 -i 读它。
      sops.secrets."vars/shared/${ipPushKeyName}/key".owner = "root";

      launchd.daemons.work-macbook-ip-push.serviceConfig = {
        # 不传远端命令：authorized_keys 里那条是强制命令，客户端给什么都会被它替换，
        # 所以传了也没用。也不能用 -N（那是「不执行远端命令」），那样强制命令不会跑，
        # 连接会一直挂到超时。
        ProgramArguments = [
          "/usr/bin/ssh"
          "-i"
          config.sops.secrets."vars/shared/${ipPushKeyName}/key".path
          "-o"
          "IdentitiesOnly=yes"
          "-o"
          "BatchMode=yes"
          "-o"
          "ConnectTimeout=10"
          # devbox 的主机公钥走 TOFU，记在 root 的 known_hosts（只第一次写）。
          "-o"
          "StrictHostKeyChecking=accept-new"
          "-o"
          "UserKnownHostsFile=/var/root/.ssh/known_hosts"
          "-o"
          "LogLevel=ERROR"
          "${ipPushDevboxUser}@${ipPushDevboxHost}"
        ];
        StartInterval = 300;
        RunAtLoad = true;
        StandardErrorPath = "/var/log/work-macbook-ip-push.log";
        StandardOutPath = "/var/log/work-macbook-ip-push.log";
      };
    };

  flake.sysModules.work =
    { pkgs, ... }:
    {
      imports = [
        self.sysModules.codex
        work-common
        ipPushGenerator
      ];

      # 装进 /run/current-system/sw/bin（system-manager 的 profile），路径因此在
      # authorized_keys 里可以写死，activation 换代也不会失效。
      environment.systemPackages = [
        (pkgs.writeScriptBin "set-work-macbook-ip" ''
          #!${pkgs.runtimeShell}
          set -eu

          # 参数是 authorized_keys 里那条强制命令展开的 $SSH_CLIENT
          # （"<ip> <port> <server-port>"）：sshd 自己设的，客户端改不了。
          ip=''${1%% *}
          case "$ip" in
            "" | *[!0-9.]*)
              echo "set-work-macbook-ip: unexpected peer: ''${1:-<unset>}" >&2
              exit 1
              ;;
          esac

          # 原地改写（cat >），不要 mv：/etc/hosts 的 inode 和权限要保住。
          tmp=$(mktemp)
          trap 'rm -f "$tmp"' EXIT
          ${pkgs.gnugrep}/bin/grep -v -E '[[:space:]]work-macbook([[:space:]]|$)' /etc/hosts > "$tmp" || true
          printf '%s work-macbook\n' "$ip" >> "$tmp"

          if ${pkgs.diffutils}/bin/cmp -s "$tmp" /etc/hosts; then
            exit 0 # 没变就什么都不做，也不会刷新日志
          fi

          cat "$tmp" > /etc/hosts
          echo "work-macbook -> $ip"
        '')
      ];
    };
}
