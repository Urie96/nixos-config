{ self, ... }:
{
  flake.nixosModules.harmonia =
    { config, pkgs, ... }:
    {
      # 共享签名 key（nix-signing）：下面 signKeyPaths 会用它给 narinfo 签名，
      # 所以这台机器也要声明那个 generator。模块自带 key，重复 import 会被去重。
      imports = [ self.nixosModules.nix-signing ];

      # 旧缓存 key，只为过渡期兼容历史保留；等所有消费该缓存的机器都信任
      # cache.lubui.com-1 后，这个 generator（连同 vars 里的值）就可以删了。
      clan.core.vars.generators.harmonia = {
        files."harmonia.secret" = { };
        files."harmonia.pub".secret = false;
        runtimeInputs = with pkgs; [ nix ];
        script = ''
          nix-store --generate-binary-cache-key cache.lubui.com-2 $out/harmonia.secret $out/harmonia.pub
        '';
      };

      # signKeyPaths 可以给多把 key：harmonia 会给每把 key 各写一行 `Sig:`，
      # 客户端只要信任其中任意一把就能验过（nix 的 checkSignatures 是「任一签名
      # 有效即通过」）。所以过渡期两把同时签：
      #   - cache.lubui.com-2（旧缓存 key）：还没信任新公钥的客户端靠它兼容历史；
      #   - cache.lubui.com-1（共享签名 key）：三台构建机也用它签构建产物。
      services.harmonia.cache = {
        enable = true;
        signKeyPaths = [
          config.clan.core.vars.generators.harmonia.files."harmonia.secret".path
          config.clan.core.vars.generators.nix-signing.files."nix-signing.secret".path
        ];
        settings = {
          priority = 30;
        };
      };

      services.nginx.virtualHosts."cache.lubui.com" = {
        addSSL = true;
        useACMEHost = "lubui.com";

        locations."/" = {
          proxyPass = "http://127.0.0.1:5000";
          proxyWebsockets = true;
        };
      };
    };
  flake.sysModules.harmonia =
    { config, ... }:
    {
      # system-manager 没有 harmonia 模块，直接用 nixpkgs 的 NixOS 模块。
      imports = [ "${self.inputs.nixpkgs.outPath}/nixos/modules/services/networking/harmonia.nix" ];

      # 生成端：和 NixOS 上的 clan 写法一样，写在消费它的模块里。
      # devbox 的假机器会把这段声明搬进 clan（见 modules/machines/devbox/default.nix）。
      # 内容是 `<key-name>:<base64-secret>`，对应公钥 `devbox-1:…`；harmonia 用它给
      # narinfo 签名，niks3 也用它签（modules/services/niks3-work.nix）。它是 devbox
      # 本机的 key（和共享的 cache.lubui.com-1 不是同一把），换 key = 所有信任
      # devbox-1 的客户端失效，所以只按值迁移，不重新生成。
      clan.core.vars.generators.nix-sign.prompts.secret = {
        type = "hidden";
        persist = true;
        description = "devbox 缓存签名私钥（<name>:<base64>，公钥 devbox-1:EHo6uXsF6SnbTmjmnB4CWua3VGrLeaI5PFVBPwkWPAE=）";
      };

      # 消费端：harmonia 是 DynamicUser + LoadCredential（systemd 以 root 读文件），
      # 所以签名私钥 owner = niks3（niks3 服务要读）也不影响它。
      services.harmonia.cache = {
        enable = true;
        signKeyPaths = [ config.sops.secrets."vars/per-machine/devbox/nix-sign/secret".path ];
        settings.priority = 30;
      };
    };
}
