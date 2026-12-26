let
  getBasePkgs =
    {
      self',
      pkgs,
      ...
    }:
    # 被包裹的包（lazygit/neovim/yazi/tmux 等）不在这里列：
    # 它们由各自 wrapper 导出的 `<class>Modules.<name>` 安装，
    # 在 modules/scene/base.nix、full.nix 里按名字引用。
    # 有 HM 模块的程序（fish、pi、herdr）也不在这里：包由 HM 自己装。
    (with self'.packages; [
      copy
      pick-window
      slim-kitten
      xopen
      translate
      find-project-root
      fmt-file
      lazydeck
    ])
    ++ (with pkgs; [
      eza
      nmap
      which
      gzip
      gawk
      pkg-config
      file
      proxychains-ng
      python3
      gh
      file
      age
      http-server
      lsof
      cookiecutter
      sqlite
      procps

      bat
      delta

      pv
      just
      argc

      fd
      fzf
      ripgrep
      rsync
      gnumake
      wget
      curl

      findutils
      coreutils
      gnused
      gnugrep
      jq
      fx
      moreutils
      bottom
      zellij
      tree
      zoxide
      nh
      pstree

      p7zip
      xz
      unzip
      gnutar
      gcc
      tea
      rbw
      pinentry-tty
      nix-tree
    ]);

  getNeovimPkgs = { pkgs, ... }: with pkgs;
    [
      marksman
      # sqls
      yaml-language-server
      lua-language-server
      gopls
      thrift-ls
      typos-lsp
      typos
      nil
      pyright
      just-lsp
      vscode-langservers-extracted
      bash-language-server
      typescript-language-server
      # rime-ls
      markdownlint-cli
      sqlfluff
      # sqls
      ruff
      imagemagick
      # ghostscript # pdf处理
      tectonic # latex 处理
      gomodifytags
      # delve
      shellcheck
      ffmpeg-headless

      nixfmt
      shfmt
      sqlfluff
      taplo
      gofumpt
      stylua
      rustfmt
      prettierd
      biome
      python3Packages.libxml2
      # golines
    ];

  getPreviewPkgs = { pkgs, ... }: with pkgs;
    [
      chafa
      poppler-utils
      librsvg
      resvg
      exiftool
      # foxtrot
      # nc2mp3
      pandoc
      libarchive
      imagemagick
      woff2
      # asciinema
      # glow
    ];

  getLanguagePkgs = { pkgs, ... }: with pkgs;
    [
      go
      cargo
      nodejs
      pnpm
      uv
    ];

  getExtraPkgs =
    {
      pkgs,
      self',
      ...
    }:
    let
      nur = self'.packages;
    in
    with pkgs;
    [
      # himalaya/mbsync/notmuch/vdirsyncer/todoman 由各自的
      # `<class>Modules.<name>` 安装（见 modules/scene/full.nix）；rclone 走 Home
      # Manager 的 programs.rclone（见 modules/features/rclone.nix），mitmproxy 走
      # Home Manager 的 home.packages（见 modules/features/mitmproxy）。
      nur.lazydeck
      # ffmpeg-skill 5.x 的 Rust CLI（SKILL.md 让 agent 直接跑 `ffmpeg-skill …`，要在 PATH 上）；
      # 说明书本身由 flake.skills.ffmpeg-skill 提供（modules/features/pi/default.nix 的 skills 列表）
      nur.ffmpeg-skill

      yq-go
      msmtp
      # Calendar tools
      khal
      # Contacts
      khard
      mpv
    ];

  # full = 下面所有包集的并集，顺序与上面定义一致。
  getFullPkgs =
    args:
    (getBasePkgs args)
    ++ (getNeovimPkgs args)
    ++ (getPreviewPkgs args)
    ++ (getLanguagePkgs args)
    ++ (getExtraPkgs args);
in
{
  flake.nixosModules.basePkgs =
    {
      pkgs,
      inputs',
      self',
      ...
    }@args:
    {
      environment.systemPackages =
        (getBasePkgs args)
        ++ (with pkgs; [
          netcat-openbsd
        ]);
    };

  flake.darwinModules.basePkgs =
    {
      pkgs,
      inputs',
      self',
      ...
    }@args:
    {
      environment.systemPackages = (getBasePkgs args) ++ [ pkgs.terminal-notifier ];
    };

  flake.sysModules.basePkgs =
    {
      pkgs,
      inputs',
      self',
      ...
    }@args:
    {
      environment.systemPackages = getBasePkgs args;
    };

  flake.droidModules.basePkgs =
    {
      pkgs,
      inputs',
      self',
      ...
    }@args:
    {
      environment.packages = getBasePkgs args;
    };

  flake.nixosModules.fullPkgs =
    {
      pkgs,
      inputs',
      self',
      ...
    }@args:
    {
      environment.systemPackages = getFullPkgs args;
    };

  flake.darwinModules.fullPkgs =
    {
      pkgs,
      inputs',
      self',
      ...
    }@args:
    {
      environment.systemPackages =
        (getFullPkgs args)
        ++ (with pkgs; [
          inputs'.strace-macos.packages.default
          sqlite
          # ncmdump
          qrencode
          # clipboard-jh 0.10+ 在 macOS 上用 Cocoa/ARC 编译（-fobjc-arc），但 nixpkgs 默认
          # 用 gcc15Stdenv 构建，g++ 不支持该选项导致编译失败。覆盖为 clangStdenv 恢复可用。
          (clipboard-jh.override { gcc15Stdenv = pkgs.clangStdenv; })
          netcat-gnu # openbsd mac 不可用
          android-tools
          scrcpy
        ])
        ++ (with self'.packages; [
          mac-ocr
          cliclick
        ]);

      # homebrew.casks = [ "arc" ];
    };

  flake.sysModules.fullPkgs =
    {
      pkgs,
      inputs',
      self',
      ...
    }@args:
    {
      environment.systemPackages = getFullPkgs args;
    };

  # flake.droidModules.fullPkgs =
  #   {
  #     pkgs,
  #     inputs',
  #     self',
  #     ...
  #   }@args:
  #   {
  #     environment.packages = getFullPkgs args;
  #   };
}
