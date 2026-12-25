{ self, ... }:
{
  # fish 走 Home Manager 的 `programs.fish`。
  #
  # 以前这里是一个 nix-wrapper-modules 包出来的 fish wrapper
  # （`flake.wrappers.fish`，`modules/wrappers/fish/`），登录 shell 指向那个 wrapper。
  # 问题出在 wrapper 本身是 nix 的 binary wrapper：它 exec 真 fish 时会重建 argv，
  # 把 sshd 传进来的 argv[0]（`-fish`）换成真 fish 的路径，fish 于是认不出自己是
  # login shell（fish 用 argv[0] 开头有没有 `-` 判断 login）：
  #
  #   $ exec -a -fish <真 fish>  -c 'status is-login; and echo LOGIN; or echo NOTLOGIN'
  #   LOGIN
  #   $ exec -a -fish <wrapper>  -c 'status is-login; and echo LOGIN; or echo NOTLOGIN'
  #   NOTLOGIN
  #
  # `ssh <host>` 的交互会话因此不跑任何 login-only 的配置：
  #   · nix-on-droid 生成的 /etc/fish/config.fish（modules/environment/shell.nix）里
  #     `if status is-login` 包着的
  #     `fenv source .../nix-on-droid-session-init.sh` 不执行 →
  #     `environment.sessionVariables`（PULSE_SERVER、DINIT_SOCKET_PATH、NIX_LD…）
  #     在 ssh 会话里全部缺失。表现就是 ssh 里跑 mpv 报
  #     `[ao/pulse] Init failed: Connection refused`（或连上 autospawn 的
  #     auto_null sink，能播但没声）；
  #   · nixpkgs / nix-darwin 的 /etc/fish/config.fish 里 loginShellInit 同理。
  #
  # 换成未经包装的 `pkgs.fish` 当登录 shell 后 argv[0] 原样到达 fish，判定恢复。
  # 原来 wrapper 提供的东西在这里用 Home Manager 的等价选项补回：
  # direnv + nix-direnv、devenv hook、shellInit、conf.d、functions。
  flake.homeModules.fish =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      # ./functions 下的每个 *.fish 文件就是一个函数体（不含 `function … end`），
      # 文件名（去掉后缀）就是函数名。
      functionFiles = lib.filterAttrs (name: type: type == "regular" && lib.hasSuffix ".fish" name) (
        builtins.readDir ./functions
      );

      # ./conf.d 下的每个 *.fish 按文件名字典序（与 fish 自身加载 conf.d 的顺序一致）
      # 拼进 interactiveShellInit。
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
      programs.fish = {
        enable = true;
        # 不要在 package 上再包一层 wrapper：见文件头，wrapper 会吃掉 sshd 传进来的
        # argv[0]。package 用默认的 pkgs.fish。
        #
        # 不让 HM 从 man page 生成 completions：fish 自带的补全更好，
        # 生成的那些会盖掉它们。
        generateCompletions = false;

        shellInit = ''
          fish_add_path -g -m /etc/profiles/per-user/$USER/bin ~/.local/bin ~/.local/state/nix/profile/bin /run/wrappers/bin /run/current-system/sw/bin /nix/var/nix/profiles/default/bin "$PNPM_HOME/bin" ~/.npm-global/bin ~/.cargo/bin /opt/homebrew/bin /opt/homebrew/sbin
        '';

        functions = lib.mapAttrs' (
          name: _: lib.nameValuePair (lib.removeSuffix ".fish" name) (builtins.readFile ./functions/${name})
        ) functionFiles;

        interactiveShellInit = lib.concatStringsSep "\n" (
          confDFiles
          ++ [
            ''
              if command -q zoxide
                  zoxide init fish | source
              end

              fish_config theme choose catppuccin-mocha --color-theme=dark
            ''
            # direnv：保留原来 wrapper 的 loadInNixShell = false ——
            # 手动进的 nix shell / nix develop 环境不能被 .envrc 顶掉。
            ''
              if not set -q IN_NIX_SHELL
                  ${lib.getExe pkgs.direnv} hook fish | source
              end
            ''
            # devenv 用 fish_prompt 事件自动激活，找不到就静默跳过，
            # 别每个 prompt 都报错。
            ''
              if command -q devenv
                  source ${./devenv.fish}
              end
            ''
          ]
        );
      };

      programs.direnv = {
        enable = true;
        nix-direnv.enable = true;
        # hook 自己写在 interactiveShellInit 里：HM 的 fish 集成没有
        # loadInNixShell 选项，而上面的 IN_NIX_SHELL 判断要保留。
        enableFishIntegration = false;
        # .direnv / .devenv* 已经由 modules/features/git.nix 忽略。
        enableGitIntegration = false;
      };

      # devenv 本体（原来由 wrapper 的 runtimePkgs 提供）
      home.packages = [ pkgs.devenv ];

      # 通用环境变量放 `home.sessionVariables`，不塞在 fish 的 shellInit 里：
      # Home Manager 会把它们生成进 hm-session-vars.sh，由 HM 生成的
      # fish/config.fish 在 shellInit 之前 source（fish -c 等非交互调用也覆盖），
      # 同时也能被 pi / pots 这类直接读 `config.home.sessionVariables` 的模块复用。
      #
      # 注意：hm-session-vars.sh 用双引号 export，`~` 不会展开，所以这里的路径
      # 都取 Home Manager 已求值好的绝对路径（XDG 目录直接用 `config.xdg.*Home`，
      # 默认与原来的 `~/.cache` 等一致）。
      #
      # HF_ENDPOINT 系统层已经给了（NixOS 是 sessionVariables，darwin /
      # system-manager 是 variables），这里仍保留一份给 nix-on-droid：那边的系统
      # sessionVariables 只在 login shell 里 source，`ssh <droid> fish -c` 这类
      # 非登录路径靠 HM 的用户级 fish/config.fish 从 home.sessionVariables 拿到。
      #
      # 已知代价：hm-session-vars 带 `__HM_SESS_VARS_SOURCED` guard，从已带该
      # 变量的长命父进程里起的新 shell 不会重新 source；放在 shellInit 则每个 fish
      # 进程都会重设。这里按 review 统一改为 home.sessionVariables，接受该行为。
      # fish_add_path 在 shellInit 里，此时 hm-session-vars 已经先 source 过，
      # `$PNPM_HOME/bin` 仍可用。
      home.sessionVariables = {
        FZF_DEFAULT_OPTS_FILE = "${./fzfrc}";
        HF_ENDPOINT = "https://hf-mirror.com";
        LANG = "zh_CN.UTF-8";
        PNPM_HOME = "${config.xdg.dataHome}/pnpm";
        XDG_CACHE_HOME = config.xdg.cacheHome;
        XDG_CONFIG_HOME = config.xdg.configHome;
        XDG_DATA_HOME = config.xdg.dataHome;
        XDG_STATE_HOME = config.xdg.stateHome;
        EDITOR = "nvim";
      };
    };

  flake.nixosModules.fish =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      hm.imports = [ self.homeModules.fish ];

      programs.fish = {
        # 系统侧：/etc/fish/config.fish（shellInit / loginShellInit 的桥接、
        # /etc/set-environment 的 babelfish 转换）。
        enable = true;
        useBabelfish = true;
        # 以前用 `environment.etc."fish/generated_completions".source = mkForce 空目录`
        # 关掉 man page 补全，现在直接关这个开关。
        generateCompletions = false;
      };

      users.users.${config.my.mainUser.name}.shell = pkgs.fish;
    };

  flake.darwinModules.fish =
    {
      config,
      pkgs,
      ...
    }:
    {
      hm.imports = [ self.homeModules.fish ];

      programs.fish = {
        enable = true;
        useBabelfish = true;
      };

      users.users.${config.system.primaryUser}.shell = pkgs.fish;
    };

  # system-manager 没有 programs.fish（也就没有 /etc/fish），只负责把登录 shell
  # 指过去；fish 的配置全在 Home Manager 里。
  flake.sysModules.fish =
    { config, pkgs, ... }:
    {
      hm.imports = [ self.homeModules.fish ];
      users.users.${config.my.mainUser.name}.shell = pkgs.fish;
    };

  # nix-on-droid 的 /etc/fish/config.fish 由它自己的
  # modules/environment/shell.nix 生成（login shell 时 fenv source session-init），
  # 所以这里同样只要指好登录 shell。
  flake.droidModules.fish =
    { lib, pkgs, ... }:
    {
      hm.imports = [ self.homeModules.fish ];
      user.shell = lib.getExe pkgs.fish;
    };
}
