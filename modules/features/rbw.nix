{ self, ... }:
let
  homeModule =
    { pkgs, ... }:
    {
      programs.rbw = {
        enable = true;
        settings = {
          email = "lubui.com@gmail.com";
          base_url = "https://pw.lubui.com:8443";
          lock_timeout = 999999999;
          sync_interval = 3600;
          # nixpkgs 已移除无变体的 `pinentry`（会直接 throw）；原来配置里写的
          # "pinentry" 实际靠 PATH 里的 pinentry-tty（见 pkgsets），macOS 用原生弹窗。
          pinentry = if pkgs.stdenv.hostPlatform.isDarwin then pkgs.pinentry_mac else pkgs.pinentry-tty;
        };
      };
    };
in
{
  # Home Manager 入口。
  flake.homeModules.rbw = homeModule;

  # 安装入口：场景/机器文件里 `imports = with self.<class>; [ rbw ]`。
  flake.nixosModules.rbw = {
    hm.imports = [ self.homeModules.rbw ];
  };

  flake.darwinModules.rbw = {
    hm.imports = [ self.homeModules.rbw ];
  };

  flake.sysModules.rbw = {
    hm.imports = [ self.homeModules.rbw ];
  };

  flake.droidModules.rbw = {
    hm.imports = [ self.homeModules.rbw ];
  };
}
