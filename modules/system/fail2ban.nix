# fail2ban：把反复认证失败的源 IP 直接封掉，主要给公网暴露的 sshd 兜底。
#
# 背景（2026-11-29）：home-server 把 22 端口开在 WAN 口（modules/system/router.nix），
# 扫描器一天打几万次未认证连接，把 sshd 的 MaxStartups 槽位占满，连局域网内的正常
# 客户端都会被 "Connection closed by 192.168.1.7 port 22" 掐掉；OpenSSH 自带的
# PerSourcePenalties 只对「已经失败过」的 IP 生效，扛不住换 IP 的洪泛。
#
# 几个默认值正好合用，不用额外配：
#   - DEFAULT backend = systemd：直接读 journald，不需要 /var/log/auth.log。
#   - sshd jail 由 nixpkgs 自动生成（services.openssh.enable 时），端口取自
#     services.openssh.ports。
#   - banaction：nftables 开启时是 nftables-multiport，否则 iptables-multiport；
#     firewall 包顺带给了 nft / iptables 二进制。
#   - fail2ban 1.1.1 的 sshd filter 的 journalmatch 已包含 `_COMM=sshd-session`，
#     OpenSSH 9.8 之后会话进程改名不会漏匹配（这点已在 home-server 上核对过
#     journal 的 _COMM 字段）。
{
  flake.nixosModules.fail2ban =
    { config, lib, ... }:
    {
      # 没有防火墙时 fail2ban 只能自己往内核里插规则，nixpkgs 还会在 eval 期报
      # warning（"fail2ban can not be used without a firewall"），所以只在有防火墙
      # 的机器上开（nixos-desktop 是 networking.firewall.enable = false）。
      services.fail2ban = {
        enable = lib.mkDefault (config.networking.firewall.enable || config.networking.nftables.enable);

        bantime = "1h";
        maxretry = 3;

        # 惯犯阶梯封禁：1h → 2h → 4h …，封顶一周；rndtime 打散解封时刻，
        # 免得被封的 IP 卡着整点重连。
        bantime-increment = {
          enable = true;
          maxtime = "1w";
          rndtime = "10m";
        };

        # 局域网永不封：home-server 的 LAN 是 192.168.2.0/24，WAN 侧上游是
        # 192.168.1.0/24。这样被 MaxStartups 掐断而记成
        # "Connection closed by <ip> port 22 [preauth]" 的自家连接不会反过来把自己封掉。
        # （127.0.0.1/8 和 ::1 由 nixpkgs 模块自己加，不用重复写。）
        ignoreIP = [
          "192.168.1.0/24"
          "192.168.2.0/24"
        ];

        jails.sshd.settings = {
          # 默认 mode = normal 只把「用户名不存在/密码错」算失败，而 home-server 的
          # 洪泛源大多只建连、连用户名都不报（日志里是
          # "Connection closed by authenticating user root <ip> [preauth]"），
          # normal 模式下永远封不掉，必须用 aggressive（= ddos + extra）才计数。
          mode = "aggressive";
          # 比默认 3 宽松一档：手机/基站抖出来的半截连接别攒够 3 次就被封 1h。
          maxretry = 5;
        };
      };
    };
}
