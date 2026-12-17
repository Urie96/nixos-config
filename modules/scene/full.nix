{ self, ... }:
{
  flake.nixosModules.full = { config, ... }: {
    imports = with self.nixosModules; [
      base
      rclone
      himalaya
      mbsync
      notmuch
      mitmproxy
      vdirsyncer
      todoman
      fullPkgs
      herdr
      dotfiles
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
        himalaya
        mbsync
        notmuch
        mitmproxy
        vdirsyncer
        todoman

        fullPkgs
        herdr
        dotfiles
        kitty
        zen-browser
        tinycast
      ];
    };

  flake.sysModules.full = { config, ... }: {
    imports = with self.sysModules; [
      base
      rclone
      himalaya
      mbsync
      notmuch
      mitmproxy
      vdirsyncer
      todoman
      fullPkgs
      herdr
      dotfiles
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
      ];
    };
}
