{
  flake.nixosModules.wsl-windows =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.my.wsl;

      # ── 家目录文件 ────────────────────────────────────────────────────────────
      # 目标只给相对 Windows 家目录的路径，绝对路径由脚本运行时问 Windows 要。
      fileEntries = lib.mapAttrsToList (
        name: value:
        {
          inherit name;
          source =
            if value.source != null then
              value.source
            else
              pkgs.writeText "windows-home-${lib.replaceStrings [ "/" ] [ "-" ] name}" value.text;
        }
      ) cfg.home.file;

      # ── 字体 ──────────────────────────────────────────────────────────────────
      fontDirs = map (p: "${p}/share/fonts") cfg.fonts.packages;
      fontDirsArg = lib.concatMapStringsSep " " (d: lib.escapeShellArg d) fontDirs;
      nameFilter = lib.concatMapStringsSep " -o " (n: "-name ${lib.escapeShellArg n}") cfg.fonts.include;

      # 每一步独立成段，加新东西（注册表项、WSLg 配置……）就在这里多一段。
      # 每段自己负责幂等：内容相同就跳过，注册表用 `/f` 覆盖写。
      fileSection = lib.optionalString (fileEntries != [ ]) ''
        copy_srcs=(${lib.concatMapStringsSep " " (e: lib.escapeShellArg "${e.source}") fileEntries})
        copy_names=(${lib.concatMapStringsSep " " (e: lib.escapeShellArg e.name) fileEntries})

        files_changed=0
        files_same=0
        for i in "''${!copy_srcs[@]}"; do
          src="''${copy_srcs[$i]}"
          dest=$windows_home/"''${copy_names[$i]}"

          if [ -f "$dest" ] && cmp -s "$src" "$dest"; then
            files_same=$((files_same + 1))
            continue
          fi

          mkdir -p "$(dirname "$dest")"
          if install -m 0644 "$src" "$dest"; then
            files_changed=$((files_changed + 1))
            echo "  写入 $dest"
          else
            echo "warning: 写入失败: $dest" >&2
            failed=$((failed + 1))
          fi
        done
        echo "家目录文件：$files_changed 个已更新，$files_same 个未变"
      '';

      fontSection = lib.optionalString (cfg.fonts.packages != [ ]) ''
        reg_key='HKCU\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts'
        font_dir=$windows_home/AppData/Local/Microsoft/Windows/Fonts

        if [ ! -x "$system32/reg.exe" ]; then
          echo "error: 找不到 $system32/reg.exe" >&2
          exit 1
        fi

        fonts=()
        while IFS= read -r -d "" f; do
          fonts+=("$f")
        done < <(find ${fontDirsArg} -type f \
          \( -iname '*.ttf' -o -iname '*.otf' -o -iname '*.ttc' -o -iname '*.otc' \) \
          -a \( ${nameFilter} \) -print0 2>/dev/null)

        if [ "''${#fonts[@]}" -eq 0 ]; then
          echo "error: 没有匹配到任何字体文件（检查 my.wsl.fonts.packages / include）" >&2
          failed=$((failed + 1))
        fi

        fonts_changed=0
        fonts_same=0
        for src in "''${fonts[@]}"; do
          name=''${src##*/}
          dest=$font_dir/$name

          # 比较内容而不是只看文件在不在：字体包升级后同名文件要能更新。
          if [ -f "$dest" ] && cmp -s "$src" "$dest"; then
            fonts_same=$((fonts_same + 1))
          else
            mkdir -p "$font_dir"
            # 不用 cp：store 里是 0444，drvfs 会把它映射成 NTFS 只读属性。
            if install -m 0644 "$src" "$dest"; then
              fonts_changed=$((fonts_changed + 1))
              echo "  写入 $name"
            else
              echo "warning: 复制失败（多半是字体正被 Windows 程序占用，关掉再跑）: $name" >&2
              failed=$((failed + 1))
              continue
            fi
          fi

          # 每次都对一遍注册表：用户手动删过 HKCU 条目时能自愈。
          case "''${name##*.}" in
            otf | OTF | otc | OTC) type=OpenType ;;
            *) type=TrueType ;;
          esac
          if ! reg.exe add "$reg_key" /v "''${name%.*} ($type)" /t REG_SZ \
            /d "$("$wslpath_bin" -w "$dest")" /f >/dev/null 2>&1; then
            echo "warning: 注册表写入失败: $name" >&2
            failed=$((failed + 1))
          fi
        done
        echo "字体：$fonts_changed 个已更新，$fonts_same 个未变"
        if [ "$fonts_changed" -gt 0 ]; then
          echo "重启相关 Windows 应用（或重新登录）后生效。"
        fi
      '';

      # nixos-rebuild switch 只负责把脚本装进来，Windows 侧的东西一律由这个
      # 命令做：activation 是 root、而且 WSL 的 interop 在 systemd 里不保证可用，
      # 往 Windows 家目录里以 root 身份写文件还会把属主写成管理员。
      windowsSwitch = pkgs.writeShellApplication {
        name = "windows-switch";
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

          # ── Windows 的 System32（盘符不一定是 C:）────────────────────────────
          system32=""
          for d in /mnt/[a-z]; do
            if [ -x "$d/Windows/System32/cmd.exe" ]; then
              system32=$d/Windows/System32
              break
            fi
          done
          if [ -z "$system32" ]; then
            echo "error: 找不到 Windows 的 System32，这个脚本只能在 WSL 里跑" >&2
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

          # ── Windows 家目录 ───────────────────────────────────────────────────
          # 让 Windows 自己说：Windows 侧用户名和 Linux 侧常常不一致。cmd.exe
          # 拒绝 UNC 路径当 cwd，所以先 cd 到 Windows 盘根。
          win_root=$(dirname "$(dirname "$system32")")
          windows_home_win=$(cd "$win_root" && cmd.exe /C 'echo %USERPROFILE%' | tr -d '\r\n')
          if [ -z "$windows_home_win" ]; then
            echo "error: 拿不到 %USERPROFILE%（Windows interop 可能没开）" >&2
            exit 1
          fi
          windows_home=$("$wslpath_bin" -u "$windows_home_win")
          if [ ! -d "$windows_home" ]; then
            echo "error: Windows 家目录不存在: $windows_home_win" >&2
            exit 1
          fi

          failed=0

          ${fileSection}

          ${fontSection}

          if [ "$failed" -gt 0 ]; then
            echo "有 $failed 项失败。" >&2
            exit 1
          fi
        '';
      };
    in
    {
      options.my.wsl = {
        enable = lib.mkEnableOption "把 Nix 里的东西同步到 Windows 侧（仅 WSL，命令 `windows-switch`）";

        home.file = lib.mkOption {
          type = with lib.types; attrsOf (submodule {
            options = {
              source = lib.mkOption {
                type = types.nullOr types.path;
                default = null;
                description = "复制到 Windows 家目录的文件来源（store 路径）。";
              };
              text = lib.mkOption {
                type = types.nullOr types.str;
                default = null;
                description = "文件内容，会被写成 store 里的文件再复制过去。";
              };
            };
          });
          default = { };
          example = lib.literalExpression ''
            {
              ".wslconfig".text = "[wsl2]\\nmemory=8GB\\n";
              ".gitconfig".source = ./gitconfig;
            }
          '';
          description = ''
            name 是相对 Windows 家目录的路径（可以带 `/` 建子目录），内容相同就
            跳过，所以 `windows-switch` 反复跑是安全的。
          '';
        };

        fonts = {
          packages = lib.mkOption {
            type = with lib.types; listOf package;
            default = [ ];
            example = lib.literalExpression "[ pkgs.maple-mono.NF-CN-unhinted ]";
            description = ''
              要装进 Windows 当前用户的字体包。只挑这些包 `share/fonts` 下的
              ttf/otf/ttc/otc，装法是「每用户安装」：复制到
              `%LOCALAPPDATA%\Microsoft\Windows\Fonts` 再写 HKCU 的 Fonts 键，
              不需要管理员权限。
            '';
          };

          include = lib.mkOption {
            type = with lib.types; listOf str;
            default = [ "*" ];
            example = lib.literalExpression ''
              [
                "*-Regular.ttf"
                "*-Bold.ttf"
              ]
            '';
            description = ''
              文件名白名单（find 的 `-name` 模式，可以用通配符）。默认全装：
              像 maple-mono 这种 16 个字重的包整包复制要 300 MB+，通常只需要
              Regular/Bold/Italic/BoldItalic 四个。
            '';
          };
        };
      };

      config = lib.mkIf cfg.enable {
        assertions = [
          {
            assertion = lib.all (v: (v.source == null) != (v.text == null)) (lib.attrValues cfg.home.file);
            message = "my.wsl.home.file 的每一项必须恰好设置 source 或 text 之一。";
          }
        ];

        # 字体包得先进 store，脚本才有东西可复制；顺带让 WSL 内的 fontconfig 也能用。
        fonts.packages = cfg.fonts.packages;

        environment.systemPackages = [ windowsSwitch ];
      };
    };
}
