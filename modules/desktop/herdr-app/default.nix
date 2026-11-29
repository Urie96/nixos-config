{
  # 这台机器的 Windows 侧 herdr-app（GUI）用哪些设置、哪个主题、哪些快捷键。
  #
  # 机制在 modules/windows/herdr-app.nix（flake.windowsModule.common）：
  # 选项、没装时用上游安装器装一次、把文件交给 windows.home.file 复制。
  # 这里只写选择：启不启用、settings、themes、keys。
  flake.windowsModule.herdr-app =
    { ... }:
    let
      # keys.json 里 `send:\u0017` 这样的值是真正的控制字符（这个例子是 Ctrl-W），
      # Nix 字符串没有 \u 转义，借 JSON 解析器还原。
      esc = json: builtins.fromJSON ''"${json}"'';
    in
    {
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

        # 快捷键：modifier 一律用 cmd-（Windows 上就是 Win 键），把 Ctrl 让给
        # 终端里的程序（ctrl-c/d/l/r/w/a/e/u/k/z 那一堆）。
        # 分节：global 全局，terminal 在有终端焦点时覆盖 global。
        keys = {
          global = {
            "alt-1" = "space.select:1";
            "alt-2" = "space.select:2";
            "alt-3" = "space.select:3";
            "alt-4" = "space.select:4";
            "alt-5" = "space.select:5";
            "alt-6" = "space.select:6";
            "alt-7" = "space.select:7";
            "alt-8" = "space.select:8";
            "alt-9" = "space.select:9";
            "alt-l" = "pane.go:left";
            "alt-k" = "pane.go:down";
            "alt-i" = "pane.go:up";
            "alt-j" = "pane.go:right";
            "alt-shift-j" = "pane.swap:left";
            "alt-shift-k" = "pane.swap:down";
            "alt-shift-i" = "pane.swap:up";
            "alt-shift-l" = "pane.swap:right";
            "cmd-+" = "app.zoom_in";
            "cmd--" = "app.zoom_out";
            "cmd-0" = "app.zoom_reset";
            "cmd-=" = "app.zoom_in";
            "cmd-1" = "tab.select:1";
            "cmd-2" = "tab.select:2";
            "cmd-3" = "tab.select:3";
            "cmd-4" = "tab.select:4";
            "cmd-5" = "tab.select:5";
            "cmd-6" = "tab.select:6";
            "cmd-7" = "tab.select:7";
            "cmd-8" = "tab.select:8";
            "cmd-9" = "tab.select:9";
            "cmd-l" = "tab.next";
            "cmd-j" = "tab.prev";
            "cmd-k" = "space.next";
            "cmd-i" = "space.prev";
            "alt-down" = "agent.next";
            "alt-up" = "agent.prev";
            "cmd-?" = "app.help";
            "cmd-shift-/" = "app.help";
            "cmd-b" = "layout.toggle:sidebar";
            "cmd-shift-n" = "space.new";
            "cmd-t" = "tab.new";
            "cmd-shift-k" = "mod.open:picker";
            "cmd-shift-p" = "app.palette";
            "cmd-," = "app.settings";
            "cmd-n" = "pane.split:right";
            "cmd-shift-e" = "pane.split:down";
            "cmd-w" = "tab.close";
            "cmd-x" = "pane.close";
            "cmd-z" = "pane.zoom";
            "cmd-shift-l" = "layout.switch";
            "f2" = "tab.rename";
            "shift-f2" = "space.rename";
          };
          terminal = {
            "cmd-backspace" = "send:${esc ''\u0017''}";
            "cmd-left" = "send:${esc ''\u001bb''}";
            "cmd-right" = "send:${esc ''\u001bf''}";
            "cmd-c" = "terminal.copy";
            "cmd-v" = "terminal.paste";
            "cmd-f" = "terminal.search";
            "ctrl-v" = "terminal.paste_image";
          };
        };
      };
    };
}
