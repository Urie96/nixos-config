{
  flake.overlays.lego = _final: prev: {
    # lego 的 tencentcloud provider 用 dns01.FindZoneByFqdn 找托管区，而
    # lubui.com 的 apex 是 CNAME（指向腾讯云 CDN），SOA 查询只拿到 CNAME 链，
    # 于是它一路往上退到 com.，然后报 “zone com. not found in dnspod”。
    # 补丁改成用 DNSPod 账号里的域名列表按后缀匹配最长父域；上游 5.10.2 仍
    # 使用 FindZoneByFqdn，所以 wrapper.go 这部分需要保留。
    # CleanUp 只删匹配 TXT 的修复 5.10.2 已包含，因此 patch 里不再带那一段。
    lego = prev.lego.overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ [ ./tencentcloud-zone.patch ];
    });
  };
}
