{
  # Windows 侧的 herdr-app（GUI）机制：options、没装时用上游安装器装一次、
  # 把 settings/themes 交给 windows.home.file 复制到 Windows 家目录的
  # .config/herdr-app/。
  #
  # 具体启用哪些、settings 写什么、用哪个主题属于这台机器的选择，在
  # modules/desktop/herdr-app/default.nix 里（flake.windowsModule.herdr-app）。
  flake.windowsModule.common =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.windows;
      herdrApp = cfg.herdrApp;

      # settings 用 attrset 写、转成 JSON（能加注释、能按机器覆盖）；主题是大块
      # 调色板，直接当 JSON 资产放，不逐个键抄进 Nix。
      jsonFormat = pkgs.formats.json { };
    in
    {
      options.windows.herdrApp = {
        enable = lib.mkEnableOption "没装时用上游安装器装 Windows 侧的 herdr-app，并同步下面的 settings/themes/keys 到 Windows 家目录的 .config/herdr-app/";

        settings = lib.mkOption {
          type = with lib.types; attrsOf anything;
          default = { };
          example = lib.literalExpression ''
            {
              appearance = "dark";
              theme = "catppuccin-mocha";
              telemetry = false;
            }
          '';
          description = ''
            写成 Windows 侧 `%USERPROFILE%\.config\herdr-app\settings.json` 的内容
            （空对象就整个文件都不写）。这份是权威的：herdr-app 自己在设置界面里
            改的东西会被下次 `windows-activate` 覆盖回去。
          '';
        };

        keys = lib.mkOption {
          type = with lib.types; attrsOf (attrsOf anything);
          default = { };
          example = lib.literalExpression ''
            {
              global = { "cmd-shift-t" = "tab.new"; };
              terminal = { "cmd-shift-c" = "terminal.copy"; };
            }
          '';
          description = ''
            写成 Windows 侧 `%USERPROFILE%\.config\herdr-app\keys.json`（空对象就整个
            文件都不写）。section 是 `global`、`layout:<name>`、`terminal`、`mod:<name>`，
            越具体越优先；值是命令（`name` 或 `name:value`）、`send:<文本>`、
            `<mod>.<command>`、`terminal`，也可以是 `{ command = ...; args = ...; }`。

            modifier 用 `ctrl-` / `alt-` / `shift-` / `cmd-`：`cmd-` 是平台键，
            在 Windows 上就是 Win 键。这份是权威的，herdr-app 界面里改的快捷键
            会被下次 `windows-activate` 覆盖回去。
          '';
        };

        themes = lib.mkOption {
          type = with lib.types; attrsOf path;
          default = { };
          example = lib.literalExpression ''
            {
              catppuccin-mocha = ./themes/catppuccin-mocha.json;
            }
          '';
          description = ''
            写到 `%USERPROFILE%\.config\herdr-app\themes\<name>.json` 的主题文件。
            只覆盖列在这里的，上游自带的 atom-one-dark/win98 不动。
          '';
        };
      };

      config = lib.mkIf (cfg.enable && herdrApp.enable) {
        # 配置文件由 files.nix 统一复制（它排在 herdr-app 之后）。
        windows.home.file =
          lib.mapAttrs' (
            name: path: lib.nameValuePair ".config/herdr-app/themes/${name}.json" { source = path; }
          ) herdrApp.themes
          // lib.optionalAttrs (herdrApp.settings != { }) {
            ".config/herdr-app/settings.json".source =
              jsonFormat.generate "herdr-app-settings.json" herdrApp.settings;
          }
          // lib.optionalAttrs (herdrApp.keys != { }) {
            ".config/herdr-app/keys.json".source = jsonFormat.generate "herdr-app-keys.json" herdrApp.keys;
          };

        windows.activateScript.herdr-app = {
          text = ''
            herdr_app_exe=$windows_home/AppData/Local/Programs/herdr-app/herdr-app.exe
            if [ -x "$herdr_app_exe" ]; then
              echo "herdr-app：已安装，跳过"
            elif powershell.exe -NoProfile -c \
              "irm https://releases.herdr.dev/app/install.ps1 | iex"; then
              echo "herdr-app：已安装"
            else
              # 上游用 throw 报错（退出码 1），而 writeShellApplication 默认开了
              # errexit：不接住的话后面所有段都不会跑。
              echo "warning: herdr-app 安装失败（见上面的 powershell 输出）" >&2
              failed=$((failed + 1))
            fi
          '';
        };
      };
    };
}
