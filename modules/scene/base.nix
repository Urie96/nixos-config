{ self, ... }: {
  flake.nixosModules.base = {
    imports = with self.nixosModules; [
      home
      common
      sshd
      # 客户端 ~/.ssh/config（和上面的 sshd 服务端无关），HM 模块挂在系统侧
      ssh
      nix-daemon
      # access-tokens（GitHub 限流）走 clan vars + sops include，见该模块注释
      nix-access-token
      # 所有机器共享的 API key / token：clan shared vars → sops template → fish
      api-keys
      user
      fish
      bat
      rbw
      lazygit
      pi
      neovim
      yazi
      tmux
      basePkgs
      catppuccin
      font
    ];

  };

  flake.darwinModules.base = {
    imports = with self.darwinModules; [
      fish
      bat
      rbw
      lazygit
      pi
      neovim
      yazi
      tmux
      home
      common
      sshd
      ssh
      rime
      nix-daemon
      nix-access-token
      api-keys
      basePkgs
    ];
  };

  flake.sysModules.base = {
    imports = with self.sysModules; [
      # 共享 API key：sysModules 侧同样只加 sops template
      api-keys
      home
      common
      sshd
      ssh
      nix-daemon
      user
      fish
      bat
      rbw
      lazygit
      pi
      # /etc/fonts 换成 Nix 生成的那份（字体包直接进 <dir>）。五个 class 的字体
      # 都在 modules/system/fonts.nix，入口一律叫 `font`。
      font
      neovim
      yazi
      tmux
      basePkgs
    ];
  };

  flake.droidModules.base = {
    imports = with self.droidModules; [
      # sops-nix 的 HM 模块 + 我们自己的 activation 触发器（见该文件注释）
      sops
      # 共享 API key：sops.secrets/templates 在 HM 里，fish hook 在 droid 层
      api-keys
      # GitHub token（access-tokens）同理：模板在 HM 里，!include 在 droid 层
      nix-access-token
      common
      sshd
      ssh
      fish
      bat
      rbw
      lazygit
      pi
      neovim
      yazi
      tmux
      nix-daemon
      home
      # nix-on-droid 没有 fonts.* 也没有那个 enable 占位：上游字体模块由它引入，
      # 配置在 modules/system/fonts.nix（见 modules/common/nixos-upstream.nix）
      nixos-upstream
      font
      basePkgs
    ];
  };

}
