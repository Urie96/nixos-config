# 开发机（devbox，10.37.107.28）直连 https://bjev.bytedance.net 会被服务端按源 IP
# 拦截，而 work-macbook 的源 IP 是放行的。所以在这台 Mac 上做一层 TCP 透传：开发机
# 把 bjev.bytedance.net 解析到 Mac，TLS 握手和 HTTP 语义都由真正的站点处理，只是
# 上游看到的源 IP 变成了 Mac。
#
# 为什么是 haproxy 而不是 nginx：需求只有一个端口、一个固定上游的 `accept` +
# `connect`，nginx 得用 stream 块 + 变量化 proxy_pass + resolver 去模拟，而 haproxy
# 的原生概念就是这些（frontend/backend、resolvers 周期性重解析、src ACL、tcplog）。
#
# 为什么不做 http 反代（`proxy_pass https://…` / `mode http`）：那样必须改写
# `Set-Cookie` 的 `Domain=bjev.bytedance.net` 和 302 里写死的绝对地址，改写之后开发机
# 上的浏览器和 python requests 会把 Cookie 当第三方丢掉，登录态走不通。TCP 透传下
# 证书就是站点真实的那张（开发机不用装自签 CA，也不撞 HSTS），Cookie 和跳转原样有效，
# Mac 上不存任何证书/私钥。
#
# 代价：开发机侧要一行 /etc/hosts 把域名指到 Mac（由 modules/scene/work.nix 里的
# `set-work-macbook-ip` 顺手维护，和 `work-macbook` 那行用同一个 IP），并且访问时要带
# 端口：https://bjev.bytedance.net:<listenPort>/ 。Mac 关机时这个站点在开发机上就不可用
# —— 但它本来也是被拦截的，没有更坏。
#
# 为什么不是 443/80：公司网络拦这台 Mac 的 80/443 入站（22 也是，所以 sshd-work 走了
# 2222），只能用高位端口。listenPort 已经实测从 devbox 能连进来。
#
# 端口进了 URL 这件事在纯透传下能接受：上游 302 会带上客户端请求时的端口
# （`Location: https://bjev.bytedance.net:8443/…`），而开发机上这个名字解析到的就是
# Mac，所以浏览器/curl 跟着跳转仍落在 Mac 的同一个端口上，不断链。
# 真会坏的只有一种情况：站点里写死了不带端口的绝对地址
# （`https://bjev.bytedance.net/…`）—— 那会去打 443，被网络拦。真遇到了再在 devbox 上
# 加一层 443→listenPort 的本地重定向（hosts 改指 127.0.0.1 + socat/systemd），Mac 这边
# 不用动。
#
# 注意：**不要**在这台 Mac 自己的 /etc/hosts 里加这个域名。那样 haproxy 解析上游就会
# 绕回自己（死循环），而且 Mac 本机也就访问不了这个站点了。
{ ... }:
let
  upstream = "bjev.bytedance.net";

  # Mac 上监听的端口（必须是公司网络放行的入站端口）。改这里就行，其余地方都跟着走。
  # 已知：2222 可用（sshd-work）、8443 实测可用；80/443/22 被拦。
  listenPort = "8443";
in
{
  flake.darwinModules.bjev-proxy =
    { pkgs, ... }:
    let
      conf = pkgs.writeText "haproxy-bjev.cfg" ''
        global
          maxconn 512
          # 会话日志走 stdout，由 launchd 落到 /var/log/haproxy-bjev.access.log
          # （haproxy 不能直接写文件）。不要换成 syslog：macOS 的 syslogd 会把这些
          # local0 消息丢掉，实测 /var/log/system.log 和 `log show` 里都没有。
          log stdout format raw local0 info

        defaults
          log global
          mode tcp
          option tcplog
          # 纯透传，超时给大一点：默认 10 分钟会掐掉长轮询和大下载。
          timeout connect 10s
          timeout client 1h
          timeout server 1h

        # 上游是内网 LB 上的 CNAME（inner-all.toutiao-internal-core-lb-v3.lf.bytelb.net），
        # IP 会变，所以交给 haproxy 自己的 resolver 周期性重解析（hold valid 5 分钟），
        # 不用重启 daemon。DNS 只能写 IP：公司内网 DNS 就这两个，换网络后要跟着改。
        resolvers company-dns
          nameserver dns1 10.1.0.2:53
          nameserver dns2 10.2.0.2:53
          hold valid 300s
          timeout resolve 2s
          timeout retry 1s
          resolve_retries 3

        # 入口固定 listenPort、上游固定 443：公司网络只放行高位端口的入站，
        # 所以不能再「客户端连哪个端口就转哪个端口」了。80 入口也去掉（80 同样被拦）。
        frontend bjev
          bind 0.0.0.0:${listenPort}
          # 只放行开发机（固定 10.37.107.28）和本机自测，其余一律拒。
          # 要加别的机器在这里加。
          acl allowed src 10.37.107.28 127.0.0.1
          tcp-request connection reject if !allowed
          default_backend bjev-443

        backend bjev-443
          # resolve-prefer ipv4：该域名同时有 AAAA（fdbd:dc01:fe:100b::1），而 Mac 在
          # 公司网里通常没有可用的 v6 出口，优先 v4 免得每条连接先白等一次超时。
          # init-addr none：启动时不去查 libc DNS（开机/换网时常常还不可用），
          # 等上面那个 resolver 拿到答案；拿不到就一直 DOWN，请求直接被拒。
          server bjev ${upstream}:443 resolvers company-dns resolve-prefer ipv4 init-addr none
      '';
    in
    {
      launchd.daemons.haproxy-bjev.serviceConfig = {
        ProgramArguments = [
          "${pkgs.haproxy}/bin/haproxy"
          "-f"
          (toString conf)
          # 前台跑，由 launchd 盯进程（haproxy 默认就是前台，-db 只是写明白）。
          "-db"
        ];
        # 绑高位端口本不需要 root，但 LaunchDaemon 默认就是 root（也省得再管权限）。
        # 退出后 10 秒重试，例如开机时网络还没起来、或端口被别的服务占着。
        KeepAlive = true;
        RunAtLoad = true;
        ThrottleInterval = 10;
        # 只写 stdout：会话日志（tpclog，每条连接一行）。警告/错误走 stderr 另一个
        # 文件，否则同一条警告会出现两遍（stderr 一遍、log stdout 一遍）。
        StandardOutPath = "/var/log/haproxy-bjev.access.log";
        StandardErrorPath = "/var/log/haproxy-bjev.error.log";
        # haproxy 每条连接要 2 个 fd，launchd 默认的 256 不够 maxconn 512，
        # 不抬的话启动时会警告 "cannot raise RLIMIT_NOFILE"。
        SoftResourceLimits.NumberOfFiles = 4096;
      };
    };
}
