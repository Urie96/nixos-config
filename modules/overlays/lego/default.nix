{
  flake.overlays.lego = _final: prev: {
    # lego 的 tencentcloud provider 用 dns01.FindZoneByFqdn 找托管区，而
    # lubui.com 的 apex 是 CNAME（指向腾讯云 CDN），SOA 查询只拿到 CNAME 链，
    # 于是它一路往上退到 com.，然后报 “zone com. not found in dnspod”。
    # 补丁改成用 DNSPod 账号里的域名列表按后缀匹配最长父域。
    #
    # 顺带让 CleanUp 只删自己创建的那条 TXT：apex 和通配符两个挑战共用
    # _acme-challenge.lubui.com，原实现会把同名的两条 TXT 一起删掉。
    lego = prev.lego.overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ [ ./tencentcloud-zone.patch ];
    });
  };
}
