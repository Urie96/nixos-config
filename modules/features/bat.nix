{ self, ... }:
let
  homeModule =
    { ... }:
    {
      programs.bat = {
        enable = true;
        config.theme = "Catppuccin Mocha";
      };
    };
in
{
  # Home Manager 入口。
  flake.homeModules.bat = homeModule;

  # 安装入口：场景/机器文件里 `imports = with self.<class>; [ bat ]`。
  flake.nixosModules.bat = {
    hm.imports = [ self.homeModules.bat ];
  };

  flake.darwinModules.bat = {
    hm.imports = [ self.homeModules.bat ];
  };

  flake.sysModules.bat = {
    hm.imports = [ self.homeModules.bat ];
  };

  flake.droidModules.bat = {
    hm.imports = [ self.homeModules.bat ];
  };
}
