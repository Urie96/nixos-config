{ self, ... }: {
  flake.nixosModules.base = {
    imports = with self.nixosModules; [
      home
      common
      sshd
      nix-daemon
      # access-tokens（GitHub 限流）走 clan vars + sops include，见该模块注释
      nix-access-token
      # 所有机器共享的 API key / token：clan shared vars → sops template → fish
      api-keys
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
      api-keys
      basePkgs
    ];
  };

  flake.sysModules.base = {
    imports = with self.sysModules; [
      # 声明 clan.core.vars.generators 这个 option（服务模块里照 NixOS 的写法声明
      # generator，非 clan 机器的假机器会把它们搬进 clan）。见 modules/features/clan-vars.nix
      clan-vars
      # 共享 API key：sysModules 侧同样只加 sops template
      api-keys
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
      # 声明 clan.core.vars.generators 这个 option（droid 模块里照 NixOS 的写法声明
      # generator，假机器会把它们搬进 clan）。见 modules/features/clan-vars.nix
      clan-vars
      # sops-nix 的 HM 模块 + 我们自己的 activation 触发器（见该文件注释）
      sops
      # 共享 API key：sops.secrets/templates 在 HM 里，fish hook 在 droid 层
      api-keys
      # GitHub token（access-tokens）同理：模板在 HM 里，!include 在 droid 层
      nix-access-token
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
