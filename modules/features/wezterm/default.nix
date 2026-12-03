{ inputs, self, ... }:
let
  # 与 modules/features/kitty 对应的 wezterm 配置：字体、配色、透明度和大部分
  # 快捷键都按 kitty 的设置对齐。没有对应物的部分（shader、自定义 kitten、
  # kitty 的 pane/stack 布局、scrollback pager）不搬过来，见 extraConfig 里的说明。
  homeModule =
    {
      lib,
      ...
    }:
    {
      programs.wezterm = {
        enable = true;

        # Home Manager 会用 lib.generators.toLua 把 settings 变成 Lua 表合并进 config，
        # 需要调用 wezterm API 的地方用 mkLuaInline 写成原始表达式。
        settings = {
          # 字体和 kitty 一致：Maple Mono NF CN 15pt。
          # kitty 的 extra_font.conf 用 symbol_map 按码位把符号指到 Symbols Nerd Font Mono；
          # wezterm 没有按码位映射的选项，只能靠 fallback 补 Maple 缺的符号。
          font = lib.generators.mkLuaInline ''
            wezterm.font_with_fallback {
              { family = "Maple Mono NF CN", weight = "Regular" },
              "Symbols Nerd Font Mono",
              "Noto Color Emoji",
            }
          '';
          font_size = 15;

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
          # NONE 在 macOS 上会一起隐藏标题栏（和 kitty 一致），但也就没有窗口边框；
          # 需要鼠标拖拽缩放时改成 "RESIZE"。
          window_decorations = "NONE";
          window_padding = {
            left = 0;
            right = 0;
            top = 0;
            bottom = 0;
          };

          # kitty: background_opacity 0.75 + background_blur 40
          # Linux（Wayland）的模糊由合成器负责，wezterm 只有 macOS 上的这个选项。
          window_background_opacity = 0.75;
          macos_window_background_blur = 40;
          # kitty 的 transparent_background_colors（neovim 那三个 0.9）没有逐色支持，
          # 这里把所有「文字背景」整体降到 0.9，效果接近。
          text_background_opacity = 0.9;

          # kitty: cursor_shape block / tab_bar_edge top / tab_bar_min_tabs 2
          default_cursor_style = "SteadyBlock";
          cursor_blink_rate = 0;
          enable_tab_bar = true;
          hide_tab_bar_if_only_one_tab = true;
          use_fancy_tab_bar = false;
          show_new_tab_button_in_tab_bar = false;
          tab_max_width = 32;

          # kitty: confirm_os_window_close 0
          window_close_confirmation = "NeverPrompt";
          # kitty: visual_bell_duration 0.1（不响铃）
          audible_bell = "Disabled";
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

          -- 这份文件现在给 Windows 侧的 wezterm 执行：nix-windows 从
          -- flake.homeConfigurations.wezterm（本文件末尾）取出来写进
          -- %USERPROFILE%\.config\wezterm\wezterm.lua，见 modules/machines/wsl.nix。
          -- 平台相关的东西仍然按 target_triple 分开写，这样模块直接导入到某台
          -- Linux/macOS 机器上时同一份配置也跑得通。
          local is_windows = wezterm.target_triple:find("windows") ~= nil

          -- 和 kitty 的 environment.PATH 对齐：GUI 启动（macOS 的 .app、Linux 的
          -- desktop entry）拿到的 PATH 很短，给 wezterm 启动的子进程补上系统/用户目录。
          -- Windows 的 PATH 用 ";" 分隔、目录也不一样，那边整段跳过，交给 Windows 自己的环境。
          if not is_windows then
            local home = os.getenv("HOME") or ""
            local prefix
            if wezterm.target_triple:find("linux") then
              prefix = { "/run/wrappers/bin", home .. "/bin", "/run/current-system/sw/bin" }
            else
              prefix = { home .. "/.nix-profile/bin", home .. "/bin" }
            end
            config.set_environment_variables = {
              PATH = table.concat(prefix, ":") .. ":" .. (os.getenv("PATH") or ""),
            }

            -- kitty: allow_remote_control + listen_on；对应 wezterm 的 mux unix domain，
            -- 让 `wezterm cli` 能连上已运行的实例。Windows 上没有 unix domain。
            config.unix_domains = { { name = "unix" } }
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

  flake.windowsModules.wezterm =
    let
      # 只用来「渲染配置」的临时 Home Manager 配置：内容就是上面那个
      # homeModule，加上 evalModules 要求的必填项（用户名/家目录/
      # stateVersion）。不激活、不对应真实用户，存在的唯一理由是让 nix 求出
      # xdg.configFile."wezterm/wezterm.lua" 这个文件。
      #
      # Windows 侧的 wezterm 由 winget 安装（modules/desktop/winget.nix），配置由
      # nix-windows 从这里取出来写进 %USERPROFILE%\.config\wezterm\wezterm.lua
      # （modules/machines/wsl.nix）。所以 WSL 里既不装 wezterm，也不用为了一个
      # lua 文件把整台 WSL 的 NixOS/Home Manager 求值一遍。
      #
      # pkgs 只决定 programs.wezterm.package（不会被构建），生成的 lua 与平台无关；
      # 这里和 nix-windows 的树一样用 x86_64-linux。
      homeConfiguration = inputs.home-manager.lib.homeManagerConfiguration {
        pkgs = inputs.nixpkgs.legacyPackages.x86_64-linux;
        modules = [
          homeModule
          {
            home = {
              username = "urie";
              homeDirectory = "/home/urie";
              stateVersion = "26.05";
              # 这台 nixpkgs 和 home-manager 不一定同版本，这里只要文件内容。
              enableNixpkgsReleaseCheck = false;
            };
          }
        ];
      };
    in
    {
      # %USERPROFILE%\.config\wezterm\wezterm.lua：wezterm 在 Windows 上的
      # 搜索位置之一（$XDG_CONFIG_HOME / WEZTERM_CONFIG_FILE 都没设，已确认）。
      #
      # 内容取自本文件末尾那个只用来渲染配置的临时 Home Manager 配置，不是 WSL 这台机器的 HM：
      # Windows 的 wezterm 由 winget 装（modules/desktop/winget.nix），WSL 里
      # 不装，两处也只有这一份源文件。
      #
      # 那文件里的平台分支（PATH / unix_domains）按 wezterm.target_triple 走，
      # 在 Windows 上会自动跳过 unix 的部分。
      home.file.".config/wezterm/wezterm.lua".source =
        homeConfiguration.config.xdg.configFile."wezterm/wezterm.lua".source;
    };

}
