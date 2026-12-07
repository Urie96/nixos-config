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
