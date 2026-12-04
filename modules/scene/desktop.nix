{ self, ... }:
{
  flake.nixosModules.desktop =
    {
      pkgs,
      inputs',
      ...
    }:
    {
      imports = [
        self.inputs.srvos.nixosModules.desktop
      ]
      ++ (with self.nixosModules; [
        hyprland
        sunshine
        kodi
        font
        keyd
        rime
        # kitty 的配置在 Home Manager 里（modules/features/kitty），
        # 系统侧 import 它就会装进主用户的 home profile
        kitty
        # niri
      ]);

      environment.systemPackages = with pkgs; [
        wl-clipboard # 剪切板
        cliphist # 剪切板历史
        wtype # 模拟键盘输入text

        # Desktop shell (bar, notifications, control center, OSD, lock screen)。
        # nixos-26.11 起 nixpkgs 只有 v5（C++ 重写）：包名 `noctalia`，
        # IPC 是 `noctalia msg <command>`，v4 的 `noctalia-shell ipc call ...` 已不存在。
        noctalia

        grim # 截图
        slurp # 截图选区

        chromium
        ferdium
        # inputs'.zen-browser.packages.default
        mpv

        pciutils
        usbutils
        iw
        ethtool
      ];

      # Needed so xdg-open works properly with Nix-installed apps
      environment.sessionVariables = {
        # Enable native Wayland support for Electron apps (Ferdium, etc.) and Chromium
        NIXOS_OZONE_WL = "1";
      };

      # 插入 U 盘 / 移动硬盘时自动挂载（udiskie 监听 udisks2 事件并自动挂载到 /run/media/<user>/）
      services.udisks2.enable = true;

      systemd.user.services.udiskie = {
        description = "Auto-mount removable drives on insertion";
        wantedBy = [ "graphical-session.target" ];
        serviceConfig = {
          ExecStart = "${pkgs.udiskie}/bin/udiskie";
          Restart = "on-failure";
          RestartSec = "3";
        };
      };
    };
}
