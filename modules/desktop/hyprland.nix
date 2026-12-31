{ self, ... }:
{
  # Hyprland 的 Home Manager 配置（配置本体 + hypridle 空闲锁屏服务）。
  # 由 modules/desktop/hyprland.nix 的 NixOS 模块通过 hm.imports 挂上，
  # 没有启用 Hyprland 的机器不会生成配置，也不会起 hypridle service。
  flake.homeModules.hyprland =
    { lib, ... }:
    let
      mkLuaInline = lib.generators.mkLuaInline;

      # 把 hl.dsp.* 调用包成 lua inline；bind 的 dispatch 参数是 Lua 表达式。
      bind2 = key: dispatch: {
        _args = [
          key
          (mkLuaInline dispatch)
        ];
      };
      bind3 = key: dispatch: opts: {
        _args = [
          key
          (mkLuaInline dispatch)
          opts
        ];
      };
    in
    {
      # 空闲锁屏：只在 Hyprland 会话里有意义。HM 会生成 systemd user service，
      # 因此 hyprland.lua 里不再 exec_cmd 'hypridle'。
      services.hypridle = {
        enable = true;
        settings = {
          general = {
            lock_cmd = "noctalia msg session lock";
            before_sleep_cmd = "noctalia msg session lock";
          };
          listener = [
            {
              timeout = 600;
              on_timeout = "noctalia msg session lock";
            }
            {
              timeout = 1200;
              on_timeout = "hyprctl dispatch dpms off";
              on_resume = "hyprctl dispatch dpms on";
            }
          ];
        };
      };

      # Hyprland 配置（Lua）。系统侧 modules/desktop/hyprland.nix 安装 hyprland /
      # portal / UWSM，所以 HM 这边 package/portalPackage 都设 null，
      # systemd.enable = false（session target 交给 UWSM 管，见 HM 文档）。
      wayland.windowManager.hyprland = {
        enable = true;
        package = null;
        portalPackage = null;
        systemd.enable = false;
        configType = "lua";

        settings = {
          monitor = [
            {
              output = "desc:ViewSonic Corporation VX2771-4K-HD";
              mode = "preferred";
              position = "auto";
              scale = 1.5;
            }
            {
              output = "";
              mode = "preferred";
              position = "auto";
              scale = "auto";
            }
            {
              # 虚拟输出（无显示器时用）：nixos-desktop 现在没有接物理显示器，
              # 没输出时 Sunshine / wayvnc 抓不到屏。开机时若没检测到任何输出就建
              # 一个 headless 输出；有显示器插着则跳过。
              output = "HEADLESS-1";
              mode = "1920x1080@60";
              position = "auto";
              scale = 1;
            }
          ];

          config = {
            general = {
              gaps_in = 8;
              gaps_out = 8;
              border_size = 3;
              col = {
                active_border = "rgba(7fc8ffee)";
                inactive_border = "rgba(505050aa)";
              };
              layout = "scrolling";
            };

            decoration = {
              rounding = 20;
              shadow = {
                enabled = true;
                range = 30;
                color = "rgba(00000077)";
                offset = [
                  0
                  5
                ];
              };
            };

            scrolling = {
              column_width = 1.0;
              explicit_column_widths = "0.5,0.75,1.0";
              focus_fit_method = 1;
              direction = "right";
            };

            misc.disable_hyprland_logo = true;

            input = {
              kb_layout = "us";
              numlock_by_default = true;
              repeat_delay = 200;
              repeat_rate = 25;
              follow_mouse = 1;
              touchpad = {
                tap_to_click = true;
                natural_scroll = true;
              };
            };
          };

          # 启动脚本：先等输出枚举，没有输出就建 headless 屏，然后拉起 shell 与 polkit。
          # （顺序关键：noctalia 比输出先启动会一个 layer surface 都不建。）
          on = {
            _args = [
              "hyprland.start"
              (mkLuaInline ''
                function()
                  hl.exec_cmd('sleep 1; [ "$(hyprctl monitors -j 2>/dev/null)" = "[]" ] && hyprctl output create headless; exec noctalia')
                  hl.exec_cmd('hyprpolkitagent')
                end
              '')
            ];
          };

          workspace_rule = [
            {
              workspace = "name:web";
              persistent = true;
            }
            {
              workspace = "name:dev";
              persistent = true;
            }
            {
              workspace = "name:im";
              persistent = true;
            }
          ];

          window_rule = [
            {
              match.class = "^(firefox|librewolf|chromium|chromium-browser|google-chrome|org\\.chromium\\.Chromium|brave-browser|zen|org\\.zen-browser\\.zen)$";
              workspace = "name:web";
            }
            {
              match.class = "^(com\\.mitchellh\\.ghostty|Alacritty|foot|footclient|kitty|org\\.wezfurlong\\.wezterm|xterm|emacs|neovide)$";
              workspace = "name:dev";
            }
            {
              match.class = "^(org\\.telegram\\.desktop|[Ss]ignal|[Ff]erdium|Element|discord|Slack|thunderbird|evolution|org\\.gnome\\.Fractal|im\\.nheko\\.Nheko)$";
              workspace = "name:im";
            }
            {
              match = {
                class = "^(firefox|librewolf)$";
                title = "^Picture-in-Picture$";
              };
              float = true;
            }
            {
              match = {
                class = "^(firefox|librewolf)$";
                title = "^(Firefox|LibreWolf) — Sharing Indicator$";
              };
              float = true;
            }
            {
              match.title = "^OpenSSH Authentication Passphrase request$";
              float = true;
            }
          ];

          bind = [
            # 启动器 / 工具（Noctalia v5 IPC）
            (bind3 "SUPER + space" "hl.dsp.exec_cmd('noctalia msg panel-toggle launcher')" {
              description = "App Launcher";
            })
            (bind3 "SUPER + SHIFT + D" "hl.dsp.exec_cmd('noctalia msg panel-toggle clipboard')" {
              description = "Clipboard";
            })
            (bind3 "SUPER + SHIFT + period" "hl.dsp.exec_cmd('noctalia msg panel-toggle launcher /emo')" {
              description = "Emoji Picker";
            })
            (bind3 "SUPER + ALT + L" "hl.dsp.exec_cmd('noctalia msg session lock')" {
              locked = true;
              description = "Lock Screen";
            })
            (bind3 "SUPER + A" "hl.dsp.exec_cmd('noctalia msg panel-toggle control-center audio')" {
              description = "Audio Chooser";
            })
            (bind3 "SUPER + ALT + S" "hl.dsp.exec_cmd('pkill orca || exec orca')" {
              locked = true;
            })

            # 音频 / 媒体 / 亮度（Noctalia OSD）
            (bind3 "XF86AudioRaiseVolume" "hl.dsp.exec_cmd('noctalia msg volume-up')" {
              locked = true;
              repeating = true;
            })
            (bind3 "XF86AudioLowerVolume" "hl.dsp.exec_cmd('noctalia msg volume-down')" {
              locked = true;
              repeating = true;
            })
            (bind3 "XF86AudioMute" "hl.dsp.exec_cmd('noctalia msg volume-mute')" {
              locked = true;
            })
            (bind3 "XF86AudioMicMute" "hl.dsp.exec_cmd('noctalia msg mic-mute')" {
              locked = true;
            })
            (bind3 "XF86AudioPlay" "hl.dsp.exec_cmd('noctalia msg media toggle')" {
              locked = true;
            })
            (bind3 "XF86AudioStop" "hl.dsp.exec_cmd('noctalia msg media stop')" {
              locked = true;
            })
            (bind3 "XF86AudioPrev" "hl.dsp.exec_cmd('noctalia msg media previous')" {
              locked = true;
            })
            (bind3 "XF86AudioNext" "hl.dsp.exec_cmd('noctalia msg media next')" {
              locked = true;
            })
            (bind3 "XF86MonBrightnessUp" "hl.dsp.exec_cmd('noctalia msg brightness-up')" {
              locked = true;
              repeating = true;
            })
            (bind3 "XF86MonBrightnessDown" "hl.dsp.exec_cmd('noctalia msg brightness-down')" {
              locked = true;
              repeating = true;
            })

            # 窗口
            (bind3 "SUPER + Q" "hl.dsp.window.close()" {
              description = "Close Window";
            })

            # 列导航
            (bind2 "ALT + J" "hl.dsp.focus({ direction = 'left' })")
            (bind2 "ALT + L" "hl.dsp.focus({ direction = 'right' })")
            (bind2 "ALT + SHIFT + J" "hl.dsp.window.move({ direction = 'left' })")
            (bind2 "ALT + SHIFT + L" "hl.dsp.window.move({ direction = 'right' })")

            # 显示器导航
            (bind2 "SUPER + SHIFT + left" "hl.dsp.focus({ direction = 'left' })")
            (bind2 "SUPER + SHIFT + down" "hl.dsp.focus({ direction = 'down' })")
            (bind2 "SUPER + SHIFT + up" "hl.dsp.focus({ direction = 'up' })")
            (bind2 "SUPER + SHIFT + right" "hl.dsp.focus({ direction = 'right' })")
            (bind2 "SUPER + SHIFT + CTRL + left" "hl.dsp.window.move({ direction = 'left' })")
            (bind2 "SUPER + SHIFT + CTRL + down" "hl.dsp.window.move({ direction = 'down' })")
            (bind2 "SUPER + SHIFT + CTRL + up" "hl.dsp.window.move({ direction = 'up' })")
            (bind2 "SUPER + SHIFT + CTRL + right" "hl.dsp.window.move({ direction = 'right' })")

            # 工作区切换
            (bind2 "ALT + K" "hl.dsp.focus({ workspace = 'e+1' })")
            (bind2 "ALT + I" "hl.dsp.focus({ workspace = 'e-1' })")
            (bind2 "ALT + SHIFT + K" "hl.dsp.window.move({ workspace = 'e+1' })")
            (bind2 "ALT + SHIFT + I" "hl.dsp.window.move({ workspace = 'e-1' })")

            # 命名工作区
            (bind2 "ALT + Q" "hl.dsp.focus({ workspace = 'name:web' })")
            (bind2 "ALT + W" "hl.dsp.focus({ workspace = 'name:dev' })")
            (bind2 "ALT + E" "hl.dsp.focus({ workspace = 'name:im' })")
            (bind2 "ALT + SHIFT + Q" "hl.dsp.window.move({ workspace = 'name:web' })")
            (bind2 "ALT + SHIFT + W" "hl.dsp.window.move({ workspace = 'name:dev' })")
            (bind2 "ALT + SHIFT + E" "hl.dsp.window.move({ workspace = 'name:im' })")

            # 滚轮切工作区 / 切列
            (bind2 "SUPER + mouse_down" "hl.dsp.focus({ workspace = 'e+1' })")
            (bind2 "SUPER + mouse_up" "hl.dsp.focus({ workspace = 'e-1' })")
            (bind2 "SUPER + CTRL + mouse_down" "hl.dsp.window.move({ workspace = 'e+1' })")
            (bind2 "SUPER + CTRL + mouse_up" "hl.dsp.window.move({ workspace = 'e-1' })")
            (bind2 "SUPER + mouse_right" "hl.dsp.focus({ direction = 'right' })")
            (bind2 "SUPER + mouse_left" "hl.dsp.focus({ direction = 'left' })")
            (bind2 "SUPER + CTRL + mouse_right" "hl.dsp.window.move({ direction = 'right' })")
            (bind2 "SUPER + CTRL + mouse_left" "hl.dsp.window.move({ direction = 'left' })")

            # 列宽
            (bind2 "ALT + O" "hl.dsp.layout('colresize +conf')")
            (bind2 "SUPER + minus" "hl.dsp.layout('colresize -0.1')")
            (bind2 "SUPER + equal" "hl.dsp.layout('colresize +0.1')")

            # 全屏 / 悬浮 / 退出
            (bind2 "ALT + RETURN" "hl.dsp.window.fullscreen({ mode = 'fullscreen', action = 'toggle' })")
            (bind2 "ALT + F" "hl.dsp.window.float({ action = 'toggle' })")
            (bind2 "SUPER + SHIFT + E" "hl.dsp.exit()")

            # 截图
            (bind2 "Print" "hl.dsp.exec_cmd('grim ~/Pictures/Screenshots/screenshot-$(date +%Y-%m-%d-%H-%M-%S).png')")
            (bind2 "CTRL + Print" "hl.dsp.exec_cmd('hyprshot -m output')")
            (bind2 "ALT + Print" "hl.dsp.exec_cmd('hyprshot -m window')")
          ];
        };
      };
    };

  flake.nixosModules.hyprland =
    {
      config,
      pkgs,
      self,
      ...
    }:
    {
      hm.imports = [ self.homeModules.hyprland ];

      programs.hyprland = {
        enable = true;
        # UWSM 启动：自动管理 systemd user targets（graphical-session.target 等），推荐方式
        withUWSM = true;
        # XWayland 默认开启，Steam 等 X11 应用依赖它
        xwayland.enable = true;
      };

      # Hyprland 生态常用工具
      environment.systemPackages = with pkgs; [
        hyprpaper # 壁纸
        hyprlock # 锁屏
        hypridle # 空闲管理（自动锁屏/挂起）
        hyprpicker # 屏幕取色
        hyprshot # 截图
        hyprpolkitagent # polkit 认证弹窗
        hyprsunset # 夜间护眼
      ];

      # greetd auto-starts Hyprland (via UWSM), noctalia 的锁屏负责登录界面
      # 注意: 必须用 "hyprland.desktop"（带 .desktop 后缀）而不是 "hyprland":
      #   - uwsm 才能解析到 desktop entry，从而正确设置 XDG_CURRENT_DESKTOP=Hyprland（否则变成 hyprland:Hyprland 触发警告）
      #   - entry 的 Exec 是 start-hyprland wrapper，会建立 watchdog（直接跑 hyprland 二进制会触发
      #     "启动时未使用 start-hyprland" 警告）
      services.greetd = {
        enable = true;
        settings = {
          default_session = {
            command = "${pkgs.uwsm}/bin/uwsm start hyprland.desktop";
            user = "urie";
          };
        };
      };

      # programs.kdeconnect.enable = true;

      services.gnome.gnome-keyring.enable = true;
    };
}
