{ self, ... }:
{
  # niri 的 Home Manager 配置（KDL）。跟随系统侧 modules/desktop/niri.nix 的
  # NixOS 模块通过 hm.imports 启用；当前 scene/desktop.nix 里 niri 还是注释掉的，
  # 所以暂时不会生成配置，以后换回 niri 只要重新启用系统侧 niri 即可。
  # 不装包、不建 systemd target：niri / xwayland-satellite / 会话启动都归
  # 系统侧的 programs.niri。
  flake.homeModules.niri =
    { ... }:
    {
      wayland.windowManager.niri = {
        enable = true;
        package = null;
        portalPackage = null;
        systemd.enable = false;

        settings = {
          _children = [
            { spawn-at-startup = "noctalia"; }
            { workspace._args = [ "1:web" ]; }
            { workspace._args = [ "2:dev" ]; }
            { workspace._args = [ "3:im" ]; }

            {
              output = {
                _args = [ "ViewSonic Corporation VX2771-4K-HD WJ2212900357" ];
                scale = 1.5;
              };
            }

            # 窗口规则（原 rule.kdl）
            {
              window-rule._children = [
                { match._props.app-id = "kitty"; }
                { open-maximized = true; }
              ];
            }
            {
              window-rule._children = [ { draw-border-with-background = false; } ];
            }
            {
              window-rule._children = [
                {
                  match._props.app-id = "^(firefox|librewolf|chromium-browser|google-chrome|org\\.chromium\\.Chromium)$";
                }
                { open-on-workspace = "1:web"; }
              ];
            }
            {
              window-rule._children = [
                {
                  match._props.app-id = "^(com\\.mitchellh\\.ghostty|Alacritty|foot|footclient|kitty|org\\.wezfurlong\\.wezterm|xterm|emacs|neovide)$";
                }
                { open-on-workspace = "2:dev"; }
              ];
            }
            {
              window-rule._children = [
                {
                  match._props.app-id = "^(org\\.telegram\\.desktop|[Ss]ignal|[Ff]erdium|Element|discord|Slack|thunderbird|evolution|org\\.gnome\\.Fractal|im\\.nheko\\.Nheko)$";
                }
                { open-on-workspace = "3:im"; }
              ];
            }
            {
              window-rule._children = [
                {
                  match._props = {
                    app-id = "firefox$|librewolf$";
                    title = "^Picture-in-Picture$";
                  };
                }
                { open-floating = true; }
              ];
            }
            {
              window-rule._children = [
                {
                  match._props = {
                    app-id = "firefox$|librewolf$";
                    title = "^Firefox — Sharing Indicator$|^LibreWolf — Sharing Indicator$";
                  };
                }
                { open-floating = true; }
              ];
            }
            {
              window-rule._children = [
                { match._props.title = "^OpenSSH Authentication Passphrase request$"; }
                { open-floating = true; }
              ];
            }
            {
              window-rule._children = [
                { geometry-corner-radius = 20; }
                { clip-to-geometry = true; }
              ];
            }
          ];

          input = {
            keyboard = {
              xkb.layout = "us";
              numlock = { };
              repeat-delay = 200;
              repeat-rate = 40;
            };
            touchpad = {
              tap = { };
              natural-scroll = { };
            };
            mouse = { };
            trackpoint = { };
            warp-mouse-to-focus = { };
          };

          layout = {
            gaps = 8;
            center-focused-column = "never";
            preset-column-widths._children = [
              { proportion = 0.5; }
              { proportion = 0.75; }
              { proportion = 1.0; }
            ];
            default-column-width._children = [ { proportion = 1.0; } ];
            focus-ring = {
              width = 3;
              active-color = "#7fc8ff";
              inactive-color = "#505050";
            };
            border.off = { };
            shadow = {
              softness = 30;
              spread = 5;
              offset._props = {
                x = 0;
                y = 5;
              };
              color = "#0007";
            };
          };

          prefer-no-csd = { };
          screenshot-path = "~/Pictures/Screenshots/screenshot-%Y-%m-%d-%H-%M-%S.png";
          hotkey-overlay.skip-at-startup = { };
          debug.honor-xdg-activation-with-invalid-serial = { };

          # 快捷键（原 keymap.kdl）
          binds = {
            "Mod+Shift+Slash".show-hotkey-overlay = { };

            "Super+Space" = {
              _props.hotkey-overlay-title = "App Launcher";
              spawn-sh = "noctalia msg panel-toggle launcher";
            };
            "Mod+Shift+D" = {
              _props.hotkey-overlay-title = "Clipboard";
              spawn-sh = "noctalia msg panel-toggle clipboard";
            };
            "Mod+Shift+Period" = {
              _props.hotkey-overlay-title = "Emoji Picker";
              spawn-sh = "noctalia msg panel-toggle launcher /emo";
            };
            "Super+Alt+L" = {
              _props.hotkey-overlay-title = "Lock Screen";
              spawn-sh = "noctalia msg session lock";
            };
            "Mod+A" = {
              _props.hotkey-overlay-title = "Audio Chooser";
              spawn-sh = "noctalia msg panel-toggle control-center audio";
            };
            "Super+Alt+S" = {
              _props = {
                allow-when-locked = true;
                hotkey-overlay-title = null;
              };
              spawn-sh = "pkill orca || exec orca";
            };

            # 音频（Noctalia OSD）
            "XF86AudioRaiseVolume" = {
              _props.allow-when-locked = true;
              spawn-sh = "noctalia msg volume-up";
            };
            "XF86AudioLowerVolume" = {
              _props.allow-when-locked = true;
              spawn-sh = "noctalia msg volume-down";
            };
            "XF86AudioMute" = {
              _props.allow-when-locked = true;
              spawn-sh = "noctalia msg volume-mute";
            };
            "XF86AudioMicMute" = {
              _props.allow-when-locked = true;
              spawn-sh = "noctalia msg mic-mute";
            };

            # 媒体（Noctalia OSD）
            "XF86AudioPlay" = {
              _props.allow-when-locked = true;
              spawn-sh = "noctalia msg media toggle";
            };
            "XF86AudioStop" = {
              _props.allow-when-locked = true;
              spawn-sh = "noctalia msg media stop";
            };
            "XF86AudioPrev" = {
              _props.allow-when-locked = true;
              spawn-sh = "noctalia msg media previous";
            };
            "XF86AudioNext" = {
              _props.allow-when-locked = true;
              spawn-sh = "noctalia msg media next";
            };

            # 亮度（Noctalia OSD）
            "XF86MonBrightnessUp" = {
              _props.allow-when-locked = true;
              spawn-sh = "noctalia msg brightness-up";
            };
            "XF86MonBrightnessDown" = {
              _props.allow-when-locked = true;
              spawn-sh = "noctalia msg brightness-down";
            };

            "Mod+O" = {
              _props.repeat = false;
              toggle-overview = { };
            };
            "Mod+Q" = {
              _props.repeat = false;
              close-window = { };
            };

            "Alt+J".focus-column-left = { };
            "Alt+L".focus-column-right = { };
            "Alt+Shift+J".move-column-left = { };
            "Alt+Shift+L".move-column-right = { };

            "Mod+Shift+Left".focus-monitor-left = { };
            "Mod+Shift+Down".focus-monitor-down = { };
            "Mod+Shift+Up".focus-monitor-up = { };
            "Mod+Shift+Right".focus-monitor-right = { };

            "Mod+Shift+Ctrl+Left".move-column-to-monitor-left = { };
            "Mod+Shift+Ctrl+Down".move-column-to-monitor-down = { };
            "Mod+Shift+Ctrl+Up".move-column-to-monitor-up = { };
            "Mod+Shift+Ctrl+Right".move-column-to-monitor-right = { };

            "Alt+K".focus-workspace-down = { };
            "Alt+I".focus-workspace-up = { };
            "Alt+Shift+K".move-column-to-workspace-down = { };
            "Alt+Shift+I".move-column-to-workspace-up = { };

            "Mod+WheelScrollDown" = {
              _props.cooldown-ms = 150;
              focus-workspace-down = { };
            };
            "Mod+WheelScrollUp" = {
              _props.cooldown-ms = 150;
              focus-workspace-up = { };
            };
            "Mod+Ctrl+WheelScrollDown" = {
              _props.cooldown-ms = 150;
              move-column-to-workspace-down = { };
            };
            "Mod+Ctrl+WheelScrollUp" = {
              _props.cooldown-ms = 150;
              move-column-to-workspace-up = { };
            };

            "Mod+WheelScrollRight".focus-column-right = { };
            "Mod+WheelScrollLeft".focus-column-left = { };
            "Mod+Ctrl+WheelScrollRight".move-column-right = { };
            "Mod+Ctrl+WheelScrollLeft".move-column-left = { };

            "Mod+Shift+WheelScrollDown".focus-column-right = { };
            "Mod+Shift+WheelScrollUp".focus-column-left = { };
            "Mod+Ctrl+Shift+WheelScrollDown".move-column-right = { };
            "Mod+Ctrl+Shift+WheelScrollUp".move-column-left = { };

            "Alt+Q".focus-workspace = 1;
            "Alt+W".focus-workspace = 2;
            "Alt+E".focus-workspace = 3;
            "Alt+Shift+Q".move-column-to-workspace = 1;
            "Alt+Shift+W".move-column-to-workspace = 2;
            "Alt+Shift+E".move-column-to-workspace = 3;

            "Alt+O".switch-preset-column-width = { };
            "Alt+Return".fullscreen-window = { };
            "Mod+Minus".set-column-width = "-10%";
            "Mod+Equal".set-column-width = "+10%";
            "Alt+F".toggle-window-floating = { };

            "Print".screenshot = { };
            "Ctrl+Print".screenshot-screen = { };
            "Alt+Print".screenshot-window = { };

            "Mod+Escape" = {
              _props.allow-inhibiting = false;
              toggle-keyboard-shortcuts-inhibit = { };
            };
            "Mod+Shift+E".quit = { };
          };
        };
      };
    };

  flake.nixosModules.niri =
    {
      config,
      pkgs,
      self,
      ...
    }:
    {
      hm.imports = [ self.homeModules.niri ];

      programs.niri.enable = true;

      # niri 26.x 通过 xwayland-satellite 提供 X11 兼容层（Steam 等 X11 应用依赖它）。
      # niri 启动时会从 PATH 中查找 xwayland-satellite；nixpkgs 的该包自带 Xwayland。
      environment.systemPackages = [ pkgs.xwayland-satellite ];

      # greetd auto-starts niri, noctalia's lock screen handles login
      services.greetd = {
        enable = true;
        settings = {
          default_session = {
            command = "${config.programs.niri.package}/bin/niri-session";
            user = "urie";
          };
        };
      };

      # programs.kdeconnect.enable = true;

      services.gnome.gnome-keyring.enable = true;
    };
}
