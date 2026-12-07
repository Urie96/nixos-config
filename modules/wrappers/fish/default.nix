{
  flake.wrappers.fish =
    {
      wlib,
      lib,
      pkgs,
      ...
    }:
    let
      # ./functions 下的每个 *.fish 文件自动注册成一个 fish function，
      # 文件名（去掉 .fish 后缀）就是函数名。
      functionFiles = lib.filterAttrs (name: type: type == "regular" && lib.hasSuffix ".fish" name) (
        builtins.readDir ./functions
      );

      # ./conf.d 下的每个 *.fish 文件按文件名字典序（与 fish 自身加载 conf.d 的顺序一致）
      # 拼接进 interactiveShellInit。
      confDFiles =
        let
          entries = builtins.readDir ./conf.d;
          names = lib.sort (a: b: a < b) (
            lib.filter (name: entries.${name} == "regular" && lib.hasSuffix ".fish" name) (
              builtins.attrNames entries
            )
          );
        in
        map (name: builtins.readFile ./conf.d/${name}) names;
    in
    {
      # direnv + nix-direnv 由 wrapper 自己提供（DIRENV_CONFIG 指向 wrapper 生成的
      # direnvrc），因此不用在 NixOS/darwin 上开 programs.direnv，
      # nixos / darwin / system-manager / nix-on-droid 行为一致。
      direnv = {
        enable = true;
        nix-direnv.enable = true;
        # 在 `nix shell` / `nix develop` 里不加载 direnv，避免 .envrc 把
        # 手动进入的 nix shell 环境顶掉。
        loadInNixShell = false;
      };

      # devenv 的 fish hook（./devenv.fish，带 exit / cd 回来的去重补丁）。
      # devenv 本体也由这里提供（wrapper 的 runtime PATH），不在 pkgsets.nix 里重复列。
      devenv.enable = true;

      flags."--no-config" = false;

      # 注意：API key / token 不在这里。它们是 clan shared vars，由
      # modules/features/api-keys.nix 声明 sops template，再用
      # `wrappers.fish.shellInit = lib.mkBefore "…source <path>…";` 加到各 class
      # 的 fish 配置里（那段带 `test -r`，解不出秘密的机器静默跳过）。
      shellInit = ''
        set -gx FZF_DEFAULT_OPTS_FILE ${./fzfrc}

        set -gx HF_ENDPOINT 'https://hf-mirror.com'
        set -gx LANG 'zh_CN.UTF-8'
        set -gx PNPM_HOME ~/.local/share/pnpm
        set -gx XDG_CACHE_HOME ~/.cache
        set -gx XDG_CONFIG_HOME ~/.config
        set -gx XDG_DATA_HOME ~/.local/share
        set -gx XDG_STATE_HOME ~/.local/state
        set -gx EDITOR nvim

        fish_add_path -g -m /etc/profiles/per-user/$USER/bin ~/.local/bin ~/.local/state/nix/profile/bin /run/wrappers/bin /run/current-system/sw/bin /nix/var/nix/profiles/default/bin "$PNPM_HOME/bin" ~/.cargo/bin /opt/homebrew/bin /opt/homebrew/sbin
      '';

      interactiveShellInit = lib.concatStringsSep "\n" (
        confDFiles
        ++ [
          ''
            if command -q zoxide
                zoxide init fish | source
            end

            fish_config theme choose catppuccin-mocha --color-theme=dark
          ''
        ]
      );

      shellFunctions = lib.mapAttrs' (
        name: _:
        lib.nameValuePair (lib.removeSuffix ".fish" name) {
          body = builtins.readFile ./functions/${name};
        }
      ) functionFiles;
    };

  # Home Manager 入口：装进 home profile（home.packages）。
  # 平时用不到：登录 shell 走 modules/features/fish.nix 的 programs.fish.package，
  # 这里只是让 fish 和其它 wrapper 一样有个 `self.homeModules.fish` 可用。
  flake.homeModules.fish = {
    wrappers.fish.enable = true;
  };

  flake.nixosModules.fish =
    {
      pkgs,
      config,
      lib,
      ...
    }:
    {
      programs.fish = {
        enable = true;
        package = config.wrappers.fish.wrapper;
        useBabelfish = true;
      };

      users.users.urie.shell = config.programs.fish.package;

      # shadows better builtin completions
      environment.etc."fish/generated_completions".source = lib.mkForce (
        pkgs.writeText "fish-completions" ''
          mkdir $out
        ''
      );
    };

  flake.darwinModules.fish =
    {
      config,
      ...
    }:
    {
      programs = {
        fish = {
          enable = true;
          package = config.wrappers.fish.wrapper;
          useBabelfish = true;
        };
        # direnv = {
        #   enable = true;
        #   nix-direnv.enable = true;
        # };
      };

      users.users.${config.system.primaryUser}.shell = config.programs.fish.package;
    };

  flake.sysModules.fish =
    { config, ... }:
    {
      users.users.${config.my.mainUser.name}.shell = config.wrappers.fish.wrapper;
    };

  flake.droidModules.fish =
    { config, lib, ... }:
    {
      user.shell = lib.getExe config.wrappers.fish.wrapper;
      wrappers.fish.enable = true;
    };
}
