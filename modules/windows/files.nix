{
  # 把 Nix 里的文件复制到 Windows 家目录。
  #
  # 目标只给相对 Windows 家目录的路径，绝对路径由 windows-activate 运行时问
  # Windows 要。内容相同就跳过，所以反复跑是安全的。
  #
  # 和 default.nix 一起构成 `flake.windowsModule.common`：flake-parts 会把同名
  # 输出下多个文件的定义合并成一个模块（deferredModule 的 merge 就是拼 imports）。
  flake.windowsModule.common =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.windows;

      fileEntries = lib.mapAttrsToList (name: value: {
        inherit name;
        source =
          if value.source != null then
            value.source
          else
            pkgs.writeText "windows-home-${lib.replaceStrings [ "/" ] [ "-" ] name}" value.text;
      }) cfg.home.file;
    in
    {
      options.windows.home.file = lib.mkOption {
        type =
          with lib.types;
          attrsOf (submodule {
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
          name 是相对 `windows.home.directory` 的路径（可以带 `/` 建子目录）。别的模块
          （比如 herdr-app.nix）也往这里塞条目，所以是「所有要复制的文件」的
          唯一出口。
        '';
      };

      config = lib.mkIf cfg.enable {
        assertions = [
          {
            assertion = lib.all (v: (v.source == null) != (v.text == null)) (lib.attrValues cfg.home.file);
            message = "windows.home.file 的每一项必须恰好设置 source 或 text 之一。";
          }
        ];

        windows.activateScript.files = lib.mkIf (fileEntries != [ ]) {
          # herdr-app 的 settings/themes 也从这里复制，先让它装完再写配置。
          after = [ "herdr-app" ];
          text = ''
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
        };
      };
    };
}
