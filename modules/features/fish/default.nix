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
    { lib, pkgs, ... }:
    let
      # ./functions 下的每个 *.fish 文件就是一个函数体（不含 `function … end`），
      # 文件名（去掉后缀）就是函数名。
      functionFiles = lib.filterAttrs (
        name: type: type == "regular" && lib.hasSuffix ".fish" name
      ) (builtins.readDir ./functions);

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

        # 这一层只放「只有 shell 才需要」的变量，也是 EDITOR 的唯一来源（系统层
        # 不再设置 EDITOR：非 shell 进程读的都是各自 config，比如 git 的
        # core.editor）。
        #
        # 用 shellInit 而不是 `home.sessionVariables`：shellInit 每个 fish 进程都
        # 执行，而 hm-session-vars 带 `__HM_SESS_VARS_SOURCED` guard，被长命父进程
        # 继承后新 shell 会跳过 source（见 modules/features/pi/default.nix 的教训）。
        #
        # HF_ENDPOINT 系统层已经给了（NixOS 是 sessionVariables，darwin /
        # system-manager 是 variables），这里重复一份只为 nix-on-droid：那边的
        # sessionVariables 只在 login shell 里 source，`ssh <droid> fish -c` 这种
        # 非登录路径拿不到。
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

          # ark-proxy 的本地 Bearer token：由 ark-proxy 自己生成在
          # ~/.cache/ark-proxy/token（devenv 那边装的，不是 clan var），pi 的
          # pi-image-gen 扩展拿它当 apiKey 打本机代理。读不到就什么都不设，
          # 免得 pi 拿着一串空值去请求。
          if test -r "$HOME/.cache/ark-proxy/token"
              set -gx ARK_PROXY_TOKEN (string trim < "$HOME/.cache/ark-proxy/token")
          end

          fish_add_path -g -m /etc/profiles/per-user/$USER/bin ~/.local/bin ~/.local/state/nix/profile/bin /run/wrappers/bin /run/current-system/sw/bin /nix/var/nix/profiles/default/bin "$PNPM_HOME/bin" ~/.cargo/bin /opt/homebrew/bin /opt/homebrew/sbin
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
