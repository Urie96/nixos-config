{
  # WSL 的 Windows 侧激活：把 Nix 里的东西同步到 Windows 家目录、注册表、字体、
  # 装 Windows 侧的应用。
  #
  # 这个文件只负责拼装：命令本体、公共前导（系统盘/家目录/失败计数）和
  # `windows.activateScript` 选项；具体每一步是同目录下别的文件注册的条目
  # （files.nix / fonts.nix / herdr-app/default.nix），顺序用 after/before 声明，
  # 和 home-manager 的 `home.activation.<name>.{text,after,before}` 一个思路。
  #
  # 这一整个目录都是「机制」，统一导出成 `flake.windowsModule.common`
  # （class = nixos；同名输出的多份定义由 deferredModule 合并）。
  # 「这台机器发哪些字体、herdr-app 开不开、settings 写什么」是选择，在
  # modules/desktop/font.nix 和 modules/desktop/herdr-app/ 里，导出成
  # flake.windowsModule.{font,herdr-app}。
  #
  # nixos-rebuild switch 只负责把 `windows-activate` 装进 PATH，Windows 侧的
  # 东西一律由这个命令做：activation 是 root、而且 WSL 的 interop 在 systemd 里
  # 不保证可用，往 Windows 家目录里以 root 身份写文件还会把属主写成管理员。
  flake.windowsModule.common =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.windows;

      # ── 段的顺序 ─────────────────────────────────────────────────────────────
      # 拓扑排序：`a.after = [ "b" ]` 表示 a 排在 b 后面，`a.before` 反之。
      # 引用了不存在（或被 mkIf 关掉）的名字就当作没这条依赖——这样删/关掉一段
      # 不会连累别的段。名字按字母序挑，保证排序结果稳定。
      activateOrder =
        let
          entries = cfg.activateScript;
          names = lib.attrNames entries;

          depsOf =
            name:
            lib.filter (n: lib.elem n names) (
              entries.${name}.after
              ++ lib.concatMap (other: lib.optional (lib.elem name entries.${other}.before) other) names
            );

          step =
            done:
            if lib.length done == lib.length names then
              done
            else
              let
                ready = lib.filter (n: !lib.elem n done && lib.all (d: lib.elem d done) (depsOf n)) names;
              in
              if ready == [ ] then
                throw "windows.activateScript：after/before 成环，排不出来，剩下 ${
                  lib.concatStringsSep ", " (lib.filter (n: !lib.elem n done) names)
                }"
              else
                step (done ++ [ (lib.head ready) ]);
        in
        step [ ];

      activateScript = lib.concatMapStrings (name: ''
        # ── ${name} ───────────────────────────────────────────────────────
        ${cfg.activateScript.${name}.text}
      '') activateOrder;

      windowsActivate = pkgs.writeShellApplication {
        name = "windows-activate";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.findutils
          pkgs.diffutils
        ];
        text = ''
          if [ "$(id -u)" -eq 0 ]; then
            echo "error: 不要用 root/sudo 跑：Windows 侧文件的属主会变成管理员" >&2
            exit 1
          fi

          # ── Windows 家目录 ───────────────────────────────────────────────────
          # 由 windows.home.directory 声明，不做运行时探测：路径在求值阶段就
          # 定下来，写错了这里直接报错。
          #
          # 取值（家目录变了就重跑一遍，填回 windows.home.directory）：
          #   wslpath -u "$(cd /mnt/c && cmd.exe /C 'echo %USERPROFILE%' | tr -d '\r\n')"
          windows_home=${lib.escapeShellArg cfg.home.directory}
          if [ ! -d "$windows_home" ]; then
            echo "error: windows.home.directory 指向的目录不存在: $windows_home" >&2
            echo "       改这个选项（取值命令见该选项的描述和本脚本的注释）" >&2
            exit 1
          fi

          # ── Windows 的 System32 ───────────────────────────────────────────────
          # 盘符从家目录推（/mnt/c/Users/urie9 → /mnt/c/Windows/System32），不
          # 假设一定挂在 /mnt/c：automount.root 可以改。
          win_mount=$(echo "$windows_home" | cut -d/ -f1-3)
          system32=$win_mount/Windows/System32
          if [ ! -x "$system32/cmd.exe" ]; then
            echo "error: 找不到 $system32（这个脚本只能在 WSL 里跑）" >&2
            exit 1
          fi
          export PATH="$PATH:$system32"

          wslpath_bin=/bin/wslpath
          if [ ! -x "$wslpath_bin" ]; then
            wslpath_bin=$(command -v wslpath || true)
          fi
          if [ -z "$wslpath_bin" ]; then
            echo "error: 找不到 wslpath" >&2
            exit 1
          fi

          failed=0

          ${activateScript}

          if [ "$failed" -gt 0 ]; then
            echo "有 $failed 项失败。" >&2
            exit 1
          fi
        '';
      };
    in
    {
      options.windows = {
        enable = lib.mkEnableOption "把 Nix 里的东西同步到 Windows 侧（仅 WSL，命令 `windows-activate`）";

        home.directory = lib.mkOption {
          type = lib.types.str;
          example = "/mnt/c/Users/urie9";
          description = ''
            Windows 用户目录（`%USERPROFILE%`）在 WSL 里的路径。`windows-activate`
            把它当所有 `home.file` 目标的根，并从它推盘符去拿 System32。由你声明
            而不是运行时探测，所以 Windows 侧用户名和 Linux 用户不同、盘符不是
            C:、`automount.root` 改过——都只需要在这里写一次。

            取值（在 WSL 里跑；cmd.exe 拒绝 UNC 当 cwd，所以先 cd 到 Windows 盘根）：

                wslpath -u "$(cd /mnt/c && cmd.exe /C 'echo %USERPROFILE%' | tr -d '\r\n')"

            或者在 Windows 侧的 PowerShell/cmd 里跑 `echo %USERPROFILE%` 自己换算。
          '';
        };

        activateScript = lib.mkOption {
          type =
            with lib.types;
            attrsOf (submodule {
              options = {
                text = lib.mkOption {
                  type = lib.types.lines;
                  default = "";
                  description = "这一段要跑的命令。";
                };

                after = lib.mkOption {
                  type = with lib.types; listOf str;
                  default = [ ];
                  description = "排在这些段之后（不存在的名字会被忽略）。";
                };

                before = lib.mkOption {
                  type = with lib.types; listOf str;
                  default = [ ];
                  description = "排在这些段之前（不存在的名字会被忽略）。";
                };
              };
            });
          default = { };
          example = lib.literalExpression ''
            {
              backup = {
                after = [ "files" ];
                text = "shellcheck --version >/dev/null";
              };
            }
          '';
          description = ''
            往 `windows-activate` 里塞一段脚本，名字只用来排序（也会作为注释
            出现在输出里）。所有段按 after/before 拓扑排序拼成一个脚本，
            用 `windows.activateScript.<name>.text` 写内容。

            段里可以直接用前面已经算好的变量：`$windows_home`（Windows 家目录
            的 /mnt 路径）、`$system32`（已在 PATH 里）、`$wslpath_bin`、
            `$failed`（失败计数，最后非 0 就以非 0 退出）。脚本是开
            `errexit/nounset/pipefail` 跑的，所以失败的命令要自己用 `||`、
            `if !` 接住并 `failed=$((failed + 1))`，否则整条命令直接中断。
          '';
        };
      };

      config = lib.mkIf cfg.enable {
        environment.systemPackages = [ windowsActivate ];
      };
    };
}
