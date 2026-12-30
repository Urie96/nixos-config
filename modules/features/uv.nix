{ self, ... }:
let
  homeModule =
    { ... }:
    {
      programs.uv = {
        enable = true;
        settings.index-url = "https://mirrors.tuna.tsinghua.edu.cn/pypi/web/simple";
      };
    };
in
{
  # Home Manager 入口。
  flake.homeModules.uv = homeModule;

  # 安装入口：场景/机器文件里 `imports = with self.<class>; [ uv ]`。
  flake.nixosModules.uv = {
    hm.imports = [ self.homeModules.uv ];
  };

  flake.darwinModules.uv = {
    hm.imports = [ self.homeModules.uv ];
  };

  flake.sysModules.uv = {
    hm.imports = [ self.homeModules.uv ];
  };

  flake.droidModules.uv = {
    hm.imports = [ self.homeModules.uv ];
  };
}
