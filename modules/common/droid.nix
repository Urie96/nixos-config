{
  # https://nix-community.github.io/nix-on-droid/nix-on-droid-options.html
  flake.droidModules.common =
    {
      self',
      pkgs,
      inputs',
      config,
      ...
    }:
    {
      # nix-on-droid 的 sessionVariables 最终落进
      # /etc/profile.d/nix-on-droid-session-init.sh，而这份文件在 fish 的 login
      # 分支里才被 fenv source（见 modules/features/fish/default.nix 文件头），所以
      # 对 `ssh <droid> cmd` 这类非登录会话无效。HF_ENDPOINT 属于「尽量哪都有」的
      # 变量，另有 fish 的 home.sessionVariables 一份兜底（HM 生成的
      # fish/config.fish 对 `fish -c` 也生效）；EDITOR 则只在 shell 层
      # （modules/features/fish/default.nix），这里不再设置。
      environment.sessionVariables = {
        SHELL = config.user.shell;
        HF_ENDPOINT = "https://hf-mirror.com";
      };

      # chroot container mode (upstream PR #538 naming); falls back to proot
      build.container.mode = "chroot";
      services.openssh.enable = true;
      services.openssh.authorizedKeys = [
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMWZOsC6Mx+q9rNcK/EvY5/WIJ86BDJkd/V5i+6F3qZb yangrui.0@bytedance.com"
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILngYCsNBe3TMnnpOaxTnVoOCsJq1hq+ge5pYARiNWCC lubui.com@gmail.com"
      ];

      android-integration = {
        termux-wake-lock.enable = true;
        termux-wake-unlock.enable = true;
        termux-setup-storage.enable = true;
        termux-open-url.enable = true;
        termux-open.enable = true;
        am.enable = true;
      };

      environment.etcBackupExtension = ".bak";

      time.timeZone = "Asia/Shanghai";

      system.stateVersion = "24.05";

      terminal.properties = {
        background-overlay-color = "#80000000";
        disable-terminal-session-change-toast = true;
        # Never clear $TMPDIR on app exit: the chroot session leaves root-owned
        # files in files/usr/tmp, so the app-user cleanup fails per-file, blocks
        # the main thread for seconds (and jams GC), the app lingers stuck and
        # the next launch gets killed -> "must open twice" alternation.
        delete-tmpdir-files-older-than-x-days-on-exit = -1;
        # fullscreen = true;
      };

      terminal.colors = {
        background = "#101421";
        foreground = "#fffbf6";
        cursor = "#59e1e3";
        color0 = "#2e2e2e";
        color1 = "#eb4129";
        color2 = "#abe047";
        color3 = "#f6c744";
        color4 = "#47a0f3";
        color5 = "#7b5cb0";
        color6 = "#64dbed";
        color7 = "#e5e9f0";
        color8 = "#565656";
        color9 = "#ec5357";
        color10 = "#c0e17d";
        color11 = "#f9da6a";
        color12 = "#49a4f8";
        color13 = "#a47de9";
        color14 = "#99faf2";
        color15 = "#ffffff";
      };
    };
}
