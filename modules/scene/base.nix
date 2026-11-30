{ self, ... }: {
  flake.nixosModules.base = {
    imports = with self.nixosModules; [
      home
      common
      sshd
      nix-daemon
      # access-tokens（GitHub 限流）走 clan vars + sops include，见该模块注释
      nix-access-token
      user
      fish
      lazygit
      neovim
      yazi
      tmux
      basePkgs
      catppuccin
    ];

  };

  flake.homeModules.base = {
    imports = with self.homeModules; [
      ssh
      pi
      herdr
    ];
  };

  flake.darwinModules.base = {
    imports = with self.darwinModules; [
      fish
      lazygit
      neovim
      yazi
      tmux
      home
      common
      sshd
      rime
      nix-daemon
      nix-access-token
      basePkgs
    ];
  };

  flake.sysModules.base = {
    imports = with self.sysModules; [
      # 声明 clan.core.vars.generators 这个 option（服务模块里照 NixOS 的写法声明
      # generator，非 clan 机器的假机器会把它们搬进 clan）。见 modules/features/clan-vars.nix
      clan-vars
      home
      common
      sshd
      nix-daemon
      user
      fish
      lazygit
      neovim
      yazi
      tmux
      basePkgs
    ];
  };

  flake.droidModules.base = {
    imports = with self.droidModules; [
      common
      sshd
      fish
      lazygit
      neovim
      yazi
      tmux
      nix-daemon
      home
      font
      basePkgs
    ];
  };

}
