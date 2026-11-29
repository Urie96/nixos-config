{
  # 把字体包装进 Windows 当前用户（每用户安装，不需要管理员权限）：
  # 复制到 %LOCALAPPDATA%\Microsoft\Windows\Fonts 再写 HKCU 的 Fonts 键。
  #
  # 这里只有机制和 `windows.fonts` 选项；装哪几个字体是这台机器的选择，在
  # modules/desktop/font.nix 里（flake.windowsModule.font）。
  flake.windowsModule.common =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.windows;

      fontDirs = map (p: "${p}/share/fonts") cfg.fonts.packages;
      fontDirsArg = lib.concatMapStringsSep " " (d: lib.escapeShellArg d) fontDirs;
      nameFilter = lib.concatMapStringsSep " -o " (n: "-name ${lib.escapeShellArg n}") cfg.fonts.include;
    in
    {
      options.windows.fonts = {
        packages = lib.mkOption {
          type = with lib.types; listOf package;
          default = [ ];
          example = lib.literalExpression "[ pkgs.maple-mono.NF-CN-unhinted ]";
          description = ''
            要装进 Windows 当前用户的字体包。只挑这些包 `share/fonts` 下的
            ttf/otf/ttc/otc。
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

      config = lib.mkIf cfg.enable {
        # 字体包得先进 store，脚本才有东西可复制；顺带让 WSL 内的 fontconfig 也能用。
        fonts.packages = cfg.fonts.packages;

        windows.activateScript.fonts = lib.mkIf (cfg.fonts.packages != [ ]) {
          after = [ "files" ];
          text = ''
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
              echo "error: 没有匹配到任何字体文件（检查 windows.fonts.packages / include）" >&2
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
        };
      };
    };
}
