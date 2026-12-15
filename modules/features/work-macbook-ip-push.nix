# work-macbook 的 IP 会变（笔记本换网络/换办公室），而 devbox 的 nix daemon 要连它做
# aarch64-darwin 的远程 builder。两台机都在公司内网，没有可用的内部 DNS / mDNS
# （实测跨网段组播不通、`.local` 解析不到），所以这里让**有 IP 的那一端（Mac）主动上报**：
#
#   Mac 上的 launchd 定时任务（5 分钟一次）用一条专用 key ssh 到 devbox，
#   → devbox 的 authorized_keys 里这条 key 带 `restrict,command=…` 强制命令，
#     只能执行 `set-work-macbook-ip`；
#   → 强制命令里把 sshd 设好的 `$SSH_CLIENT` 当参数传进去（客户端不可伪造）；
#   → 脚本原地改写 devbox 的 /etc/hosts 里 `work-macbook` 那一行。
#
# 于是 modules/system/nix-builders.nix 里 `hostName = "work-macbook:2222"` 一直有效：
# nix daemon 每次连接时才解析主机名，/etc/hosts 变了不需要重启 daemon。
#
# 为什么不用反向隧道：隧道要多一层 ssh（所有构建流量过两遍加密+一次中转）；而这个
# 方案只有一条一小时几百字节的上报连接，builder 仍然是 devbox 直连 Mac。
#
# 为什么不用外网 DNS（dnspod）：两台机都在内网，内网地址没必要出现在公网 DNS 上。
#
# 前提（都只能由人确认/完成）：
#   · Mac 能连到 devbox 的 sshd（22 端口）：`ssh yangrui.0@10.37.107.28 true`
#   · devbox 上 yangrui.0 是 NOPASSWD sudo（目前是 `(ALL) NOPASSWD: ALL`）；
#   · 首次生成 key 后把那把公钥手工追加到 devbox 的 ~/.ssh/authorized_keys
#     （devbox 的 sshd 是宿主的 Debian 管的，不在 system-manager 里）。那一行是：
#
#       restrict,command="/usr/bin/sudo -n /run/current-system/sw/bin/set-work-macbook-ip $SSH_CLIENT" \
#         ssh-ed25519 AAAA…<vars/shared/work-macbook-ip-push/pub/value> work-macbook-ip-push
#
#     为什么要 `$SSH_CLIENT` 这个参数：sshd 用 `sh -c "<forced command>"` 执行，
#     所以这里由 sshd 展开（客户端改不了）；而 `sudo` 会清环境变量，脚本里直接读
#     SSH_CLIENT 是拿不到的。
let
  keyName = "work-macbook-ip-push";

  # devbox 的地址写死：它是公司里固定 10.37.107.28 的开发机（gitea 的
  # ROOT_URL 也是这个 IP）。变化的是 Mac 那端，不是这一端。
  devboxHost = "10.37.107.28";
  devboxUser = "yangrui.0";

  # 共用一份声明：Mac 侧要私钥（sops 投到 /run/secrets），devbox 侧只是让
  # 假机器把 generator 登记进 clan（这样 `clan vars generate` 才知道要加密给谁）。
  # 公钥 secret = false / deploy = false：两边都不需要它落盘，注册 authorized_keys
  # 时直接读 vars/shared/<key>/pub/value 手工粘贴。
  generator =
    { pkgs, ... }:
    {
      clan.core.vars.generators.${keyName} = {
        share = true;
        files.key = { };
        files.pub.secret = false;
        files.pub.deploy = false;
        runtimeInputs = [ pkgs.openssh ];
        script = ''
          ssh-keygen -q -t ed25519 -N "" -C ${keyName} -f "$out/key"
          mv "$out/key.pub" "$out/pub"
        '';
      };
    };
in
{
  # ── Mac 侧：定时上报自己的地址 ─────────────────────────────────────────
  flake.darwinModules.work-macbook-ip-push =
    {
      config,
      ...
    }:
    {
      imports = [ generator ];

      # 私钥由 clan vars 生成、sops 投到 /run/secrets（darwin 上也是这个路径），
      # 属主 root，launchd 的系统级 daemon 正好以 root 跑。
      sops.secrets."vars/shared/${keyName}/key".owner = "root";

      launchd.daemons.work-macbook-ip-push.serviceConfig = {
        # 远端那条强制命令会忽略这里给的命令，所以不传命令，只要连接成功即可
        # （-N 不行：强制命令模式下仍然会执行远端脚本，用 -N 会直接挂住）。
        ProgramArguments = [
          "/usr/bin/ssh"
          "-i"
          config.sops.secrets."vars/shared/${keyName}/key".path
          "-o"
          "IdentitiesOnly=yes"
          "-o"
          "BatchMode=yes"
          "-o"
          "ConnectTimeout=10"
          # devbox 的主机公钥走 TOFU，记在 root 的 known_hosts 里（只第一次写）。
          "-o"
          "StrictHostKeyChecking=accept-new"
          "-o"
          "UserKnownHostsFile=/var/root/.ssh/known_hosts"
          "-o"
          "LogLevel=ERROR"
          "${devboxUser}@${devboxHost}"
        ];
        StartInterval = 300;
        RunAtLoad = true;
        StandardErrorPath = "/var/log/work-macbook-ip-push.log";
        StandardOutPath = "/var/log/work-macbook-ip-push.log";
      };
    };

  # ── devbox 侧：强制命令指向的脚本 ─────────────────────────────────────
  flake.sysModules.work-macbook-ip-push =
    { pkgs, ... }:
    {
      imports = [ generator ];

      # 装进 /run/current-system/sw/bin（system-manager 的 profile），路径因此在
      # authorized_keys 里可以写死，activation 换代也不会失效。
      environment.systemPackages = [
        (pkgs.writeScriptBin "set-work-macbook-ip" ''
          #!${pkgs.runtimeShell}
          set -eu

          # 参数是 authorized_keys 里那条强制命令展开的 $SSH_CLIENT
          # （"<ip> <port> <server-port>"）：sshd 自己设的，客户端改不了。
          # sudo 会清环境变量，所以这里只能收参数，不能直接读 SSH_CLIENT。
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
