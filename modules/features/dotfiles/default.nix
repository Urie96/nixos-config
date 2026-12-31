{ self, ... }:
let
  # 个人 dotfiles 里没有 Home Manager 模块、直接按文件挂载的部分。
  # 其他配置已经拆到各自的 feature（bat / mpv / uv / rbw）和
  # modules/desktop/{hyprland,niri}.nix。
  #
  # 注意：不再整棵软链 ./dotConfig 到 ~/.config。HM 的 xdg.configFile 会创建
  # ~/.config 目录并写各个文件，和目录软链会冲突。
  homeModule =
    {
      pkgs,
      lib,
      ...
    }:
    {
      config = {
        home.file = lib.optionalAttrs pkgs.stdenv.hostPlatform.isDarwin {
          "Library/Rime" = {
            # pkgs.rime-ice 由 overlays.rime-ice 提供，已包含 emoji 补丁与
            # modules/overlays/rime-ice/custom 里的个人配置。
            source = "${pkgs.rime-ice}/share/rime-data";
            recursive = true;
          };
        };

        xdg.configFile = {
          "lazydeck/init.lua".source = ./dotConfig/lazydeck/init.lua;
          "pip/pip.conf".source = ./dotConfig/pip/pip.conf;
          "keyd/app.conf".source = ./dotConfig/keyd/app.conf;
        };
      };
    };
in
{
  # Home Manager 入口：只装进 home profile。
  flake.homeModules.dotfiles = homeModule;

  # 安装入口：场景/机器文件里 `imports = with self.<class>; [ dotfiles ]`。
  # dotfiles 只有 Home Manager 实现，系统侧只是把它挂到主用户的 HM 上
  # （`hm` 别名见 modules/home/home.nix）。
  flake.nixosModules.dotfiles = {
    hm.imports = [ self.homeModules.dotfiles ];
  };

  flake.darwinModules.dotfiles = {
    hm.imports = [ self.homeModules.dotfiles ];
  };

  flake.sysModules.dotfiles = {
    hm.imports = [ self.homeModules.dotfiles ];
  };

  flake.droidModules.dotfiles = {
    hm.imports = [ self.homeModules.dotfiles ];
  };
}
