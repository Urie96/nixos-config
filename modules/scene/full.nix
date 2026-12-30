{ self, ... }:
{
  flake.nixosModules.full = { config, ... }: {
    imports = with self.nixosModules; [
      base
      rclone
      mitmproxy
      fullPkgs
      herdr
      dotfiles
      mpv
      uv
    ];
  };

  flake.darwinModules.full =
    {
      pkgs,
      config,
      inputs',
      ...
    }:
    {
      imports = with self.darwinModules; [
        base
        yabai
        skhd
        homebrew
        # macOS 没有 fonts.*：上游 fontconfig 模块由它引进来，配置在
        # modules/system/fonts.nix（见 modules/common/nixos-upstream.nix）
        nixos-upstream
        font

        rclone
        mitmproxy

        fullPkgs
        herdr
        dotfiles
        mpv
        uv
        kitty
        zen-browser
        tinycast
      ];
    };

  flake.sysModules.full = { config, ... }: {
    imports = with self.sysModules; [
      base
      rclone
      mitmproxy
      fullPkgs
      herdr
      dotfiles
      mpv
      uv
    ];
  };

  flake.droidModules.full =
    {
      config,
      inputs',
      self',
      pkgs,
      ...
    }:
    {
      imports = with self.droidModules; [
        base
        dinit
        cron
        audio
        update-dns
        rclone
        herdr
        dotfiles
        mpv
        uv
      ];
    };
}
