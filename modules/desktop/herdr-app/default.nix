{
  # 这台机器的 Windows 侧 herdr-app（GUI）用哪些设置、哪个主题。
  #
  # 机制在 modules/windows/herdr-app/default.nix（flake.windowsModule.common）：
  # 选项、没装时用上游安装器装一次、把文件交给 windows.home.file 复制。
  # 这里只写选择：启不启用、settings、themes。
  flake.windowsModule.herdr-app = {
    windows.herdrApp = {
      enable = true;

      settings = {
        zoom = 1.3;
        sounds.enabled = true;
        font_ligatures = true;
        terminal_line_height = 1;
        terminal_cell_width = 1;
        terminal_scroll_speed = 1;
        minimum_contrast = 1;
        appearance = "dark";
        theme = "catppuccin-mocha";
        telemetry = false;
        # 对应 modules/desktop/font.nix 里发给 Windows 的 maple-mono。
        font = "Maple Mono NF CN";
      };

      # 大块调色板直接当 JSON 资产放，不逐个键抄进 Nix。
      themes = {
        catppuccin-mocha = ./themes/catppuccin-mocha.json;
      };
    };
  };
}
