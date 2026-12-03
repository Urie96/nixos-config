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

      # 下面这些只有 Home Manager 实现，系统侧的模块只负责把对应的
      # homeModules 挂到主用户的 HM 上（见 modules/features/*）。
      herdr
      dotfiles
    ];

    hm.imports = [ self.homeModules.full ];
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

        # Home Manager 实现的：系统侧模块负责把它们挂到主用户的 HM 上。
        herdr
        dotfiles
        kitty
        zen-browser
        tinycast
      ];

      hm.imports = [ self.homeModules.full ];
    };

  flake.homeModules.full = {
    imports = with self.homeModules; [
      base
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

      # Home Manager 实现的：系统侧模块负责把它们挂到主用户的 HM 上。
      herdr
      dotfiles
    ];

    hm.imports = [ self.homeModules.full ];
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
        audio
        update-dns
        rclone

        # Home Manager 实现的：系统侧模块负责把它们挂到主用户的 HM 上。
        herdr
        dotfiles
      ];

      hm.imports = [ self.homeModules.full ];
    };
}
