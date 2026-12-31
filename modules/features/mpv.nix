{ self, ... }:
let
  homeModule =
    { ... }:
    {
      programs.mpv = {
        enable = true;
        bindings = {
          DOWN = "add volume -5";
          LEFT = "seek -30";
          RIGHT = "seek 30";
          UP = "add volume 5";
        };
      };
    };
in
{
  # Home Manager 入口。
  flake.homeModules.mpv = homeModule;

  # 安装入口：场景/机器文件里 `imports = with self.<class>; [ mpv ]`。
  flake.nixosModules.mpv = {
    hm.imports = [ self.homeModules.mpv ];
  };

  flake.darwinModules.mpv = {
    hm.imports = [ self.homeModules.mpv ];
  };

  flake.sysModules.mpv = {
    hm.imports = [ self.homeModules.mpv ];
  };

  flake.droidModules.mpv = {
    hm.imports = [ self.homeModules.mpv ];
  };
}
