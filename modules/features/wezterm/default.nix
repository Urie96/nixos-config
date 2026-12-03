{ self, lib, ... }:
let
  # 与 modules/features/kitty 对应的 wezterm 配置：配色、透明度和大部分快捷键按
  # kitty 的设置对齐；字体字号、窗口装饰按 Windows 侧实际在用的值（见
  # wezterm.lua）。没有对应物的部分（shader、自定义 kitten、kitty 的 pane/stack
  # 布局、scrollback pager）不搬过来，见 extraConfig 里的说明。
  homeModule = {
    programs.wezterm = {
      enable = true;

      # Home Manager 会用 lib.generators.toLua 把 settings 变成 Lua 表合并进 config，
      # 需要调用 wezterm API 的地方用 mkLuaInline 写成原始表达式。
      settings = {
        # 字体族和 kitty 一致，字号按 Windows 侧实际用的 13pt（kitty 是 15pt，
        # 那边窗口更小，13 看着更合适）。
        # kitty 的 extra_font.conf 用 symbol_map 按码位把符号指到 Symbols Nerd Font Mono；
        # wezterm 没有按码位映射的选项，只能靠 fallback 补 Maple 缺的符号。
        font = lib.generators.mkLuaInline ''
          wezterm.font_with_fallback {
            { family = "Maple Mono NF CN", weight = "Regular" },
            "Symbols Nerd Font Mono",
            "Noto Color Emoji",
          }
        '';
        font_size = 13;

        # wezterm 自带 Catppuccin Mocha，和 kitty 的 themeFile 一致。
        color_scheme = "Catppuccin Mocha";
        colors = {
          # 光标本体颜色，和 kitty 对齐 blaze / bubbles 的琥珀色（kitty.conf 的 #ffdd70）。
          cursor_bg = "#ffdd70";
          cursor_border = "#ffdd70";
          cursor_fg = "#1e1e2e";
          tab_bar = {
            background = "#1e1e2e";
            inactive_tab_edge = "#1e1e2e";
          };
        };

        # kitty: hide_window_decorations yes / window_padding_width 0
        # INTEGRATED_BUTTONS 把最小化/最大化/关闭画进标题栏，RESIZE 保留可拖拽缩放的
        # 边框（Windows 上边框很窄，视觉上仍接近无边框）。想和 kitty 一样彻底无边框
        # 就改成 "NONE"，代价是失去鼠标拖拽缩放。
        window_decorations = "INTEGRATED_BUTTONS|RESIZE";
        window_padding = {
          left = 0;
          right = 0;
          top = 0;
          bottom = 0;
        };

        # kitty 是 background_opacity 0.75 + background_blur 40；Windows 侧实际用
        # 0.9，比 kitty 保守一些（Windows 合成器没有背景模糊，太透会看不清）。
        window_background_opacity = 0.9;
        # Linux（Wayland）的模糊由合成器负责，wezterm 只有 macOS 上的这个选项。
        macos_window_background_blur = 40;
        text_background_opacity = 1;

        # kitty: cursor_shape block / tab_bar_edge top / tab_bar_min_tabs 2
        default_cursor_style = "SteadyBlock";
        cursor_blink_rate = 0;
        enable_tab_bar = true;
        hide_tab_bar_if_only_one_tab = true;
        use_fancy_tab_bar = false;
        show_new_tab_button_in_tab_bar = false;
        tab_max_width = 32;

        window_close_confirmation = "NeverPrompt";
        enable_scroll_bar = false;
        scrollback_lines = 10000;
        check_for_updates = false;

        # macOS 上让 option 当 alt 用（kitty: macos_option_as_alt true）。
        send_composed_key_when_left_alt_is_pressed = false;
        send_composed_key_when_right_alt_is_pressed = false;
      };

      extraConfig = ''
        -- 这里拿到的是 Home Manager 生成好的 config（settings 已经合并进去），
        -- 直接改字段即可，不用 return 表。

        -- 这份文件现在给 Windows 侧的 wezterm 执行：nix-windows 的树
        -- （flake.windowsHomeConfigurations."urie9@wsl"，见 modules/machines/wsl.nix）
        -- 求值一次 Home Manager，把这个模块生成的
        -- .config/wezterm/wezterm.lua 当成普通 file 资源写进
        -- %USERPROFILE%\.config\wezterm\wezterm.lua。
        -- 平台相关的东西仍然按 target_triple 分开写，这样模块直接导入到某台
        -- Linux/macOS 机器上时同一份配置也跑得通。

        -- 新窗口直接开进 WSL 里那台 NixOS（modules/machines/wsl.nix），
        -- 不用每次在启动菜单里选 shell。WSL 发行版在 Windows 侧 wezterm 里
        -- 以 WSL:<发行版名> 的形式出现（`wezterm cli list-domains` 可确认）。
        -- 只有 Windows 侧存在这个 domain，其他平台保持 wezterm 默认行为。
        if wezterm.target_triple:find("windows") then
          config.default_domain = "WSL:NixOS"
        end

        -- 只搬有对应物的 kitty 快捷键。kitty 那边的 pane/stack 布局
        -- （alt+i/j/k/l、alt+enter）、自定义 kitten（cmd+e / cmd+h / alt+esc）、
        -- 自定义 shader 和 scrollback pager 在 wezterm 里没有等价实现，所以没有。
        -- 没写进来的键沿用 wezterm 默认绑定。
        config.keys = {
          -- cmd+c / cmd+v：和 kitty 一样只走系统剪贴板
          { key = "c", mods = "CMD", action = wezterm.action.CopyTo "Clipboard" },
          { key = "v", mods = "CMD", action = wezterm.action.PasteFrom "Clipboard" },

          -- cmd+backspace / cmd+left / cmd+right：直接往 shell 发键（kitty send_text）
          { key = "Backspace", mods = "CMD", action = wezterm.action.SendString "\x15" },
          { key = "LeftArrow", mods = "CMD", action = wezterm.action.SendString "\x1bOH" },
          { key = "RightArrow", mods = "CMD", action = wezterm.action.SendString "\x1bOF" },

          -- 窗口和 tab
          { key = "n", mods = "CMD", action = wezterm.action.SpawnWindow },
          { key = "n", mods = "CMD|SHIFT", action = wezterm.action.SpawnWindow },
          { key = "t", mods = "CMD", action = wezterm.action.SpawnTab "CurrentPaneDomain" },
          { key = "w", mods = "CMD", action = wezterm.action.CloseCurrentTab { confirm = true } },
          { key = "j", mods = "CMD", action = wezterm.action.ActivateTabRelative(-1) },
          { key = "l", mods = "CMD", action = wezterm.action.ActivateTabRelative(1) },
          { key = "i", mods = "CMD", action = wezterm.action.ActivateTabRelative(1) },
          { key = "o", mods = "CMD", action = wezterm.action.ActivateLastTab },

          -- kitty 的 cmd+f 是把 scrollback 交给 nvim 分页；wezterm 用 copy mode 翻历史
          { key = "f", mods = "CMD", action = wezterm.action.ActivateCopyMode },
        }
      '';
    };
  };
in
{
  # Home Manager 入口：装进 home profile，配置由 programs.wezterm 管。
  flake.homeModules.wezterm = homeModule;

  # 安装入口：场景/机器文件里 `imports = with self.<class>; [ wezterm ]`。
  # wezterm 的配置只有 Home Manager 实现，系统侧只是把它挂到主用户的 HM 上
  # （`hm` 别名见 modules/home/home.nix）。
  flake.nixosModules.wezterm = {
    hm.imports = [ self.homeModules.wezterm ];
  };

  flake.darwinModules.wezterm = {
    hm.imports = [ self.homeModules.wezterm ];
  };

  flake.sysModules.wezterm = {
    hm.imports = [ self.homeModules.wezterm ];
  };

  flake.droidModules.wezterm = {
    hm.imports = [ self.homeModules.wezterm ];
  };

  # Windows 侧：nix-windows 只求值一次 Home Manager，把这个模块生成的
  # .config/wezterm/wezterm.lua 写成 Windows 家目录里的普通 file 资源
  # （wezterm 本体由 winget 装，见 modules/desktop/winget.nix）。
  flake.windowsModules.wezterm = {
    homeManager.modules = [ self.homeModules.wezterm ];
  };
}
