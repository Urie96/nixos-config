{ self, ... }:
let
  # 个人 dotfiles：把 ./dotConfig 整棵软链到 ~/.config，macOS 上再补
  # Rime 与 rbw 的固定路径。
  homeModule =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    {
      config = {
        home.file = {
          ".config" = {
            source = ./dotConfig;
            recursive = true;
          };
        }
        // (lib.optionalAttrs pkgs.stdenv.hostPlatform.isDarwin {
          "Library/Rime" = {
            # pkgs.rime-ice 由 overlays.rime-ice 提供，已包含 emoji 补丁与
            # modules/overlays/rime-ice/custom 里的个人配置。
            source = "${pkgs.rime-ice}/share/rime-data";
            recursive = true;
          };
          "Library/Application Support/rbw/config.json".source = ./dotConfig/rbw/config.json;
        });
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
