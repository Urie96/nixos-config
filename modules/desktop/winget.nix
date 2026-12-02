{
  # 这台机器的 Windows 侧（WSL 里的 Windows）装哪些程序。属性名就是 winget
  # 的包 id，精确匹配，所以拼写必须和 manifest 一致（id 和 source 只能用
  # [A-Za-z0-9._+@-]，机器级安装要过 PowerShell 的命令行，下面都满足）。
  #
  # 机制在独立仓库 nix-windows 的 modules/winget.nix 里（选项
  # `winget.packages.<id>`、read-back、卸载规则、提权），这里只写「有哪些、
  # 装在哪一级」。
  #
  # read-back 是 `winget export` 的 JSON：id 出现在里面就算「已安装」。
  # 所以 plan/check 只回答「还在不在」，不回答版本 —— 版本由各程序自己更新，
  # apply 装的时候带 --no-upgrade，已装的不动。目录里删掉一行也不会当场
  # 卸载，要等 journal 证明这个包是本树装的才卸得掉；而 apply 成功后
  # journal 会记下整份清单（包括下面这些本来就已经装着的），所以第一次
  # apply 之后，删一行就等于卸掉那个程序 —— 这是「用 nix 管理」的另一半，
  # 不是意外。
  #
  # scope 一律优先 user：装进用户目录，不弹 UAC。只有 manifest 里根本没有
  # 用户级安装程序时才写 machine（下面用 `machine` 这个别名标出来，共 20
  # 个），那类包在 apply 时每个弹一次 UAC，问在 Windows 桌面上。
  flake.windowsModules.winget =
    { ... }:
    let
      machine = {
        scope = "machine";
      };
    in
    {
      winget.packages = {
        "7zip.7zip" = machine;
        "Microsoft.PowerShell" = { };
        "Microsoft.PowerToys" = { };
        "Microsoft.VisualStudioCode" = { };
        # "wez.wezterm" = machine;
        "Autodesk.Fusion" = { };
        "Bambulab.Bambustudio" = machine;
        "KiCad.KiCad" = { };
        "ViGEm.ViGEmBus" = machine; # 将手柄模拟成ps/xbox手柄
        # "NetEase.CloudMusic" = machine;
        "Valve.Steam" = machine;
        "EpicGames.EpicGamesLauncher" = machine;
        # "LizardByte.Sunshine" = machine;
        # "VirtualDesktop.Streamer" = machine;
        "ALCPU.CoreTemp" = machine;
        "MacType.MacType" = machine;
        "Zen-Team.Zen-Browser" = machine;
        # "Baidu.BaiduNetdisk" = machine;
        # "Tencent.TIM" = machine;
        # "Tencent.WeChat" = machine;
        "Playnite.Playnite" = { };
        "xfangfang.Wiliwili" = { };
        "XBMCFoundation.Kodi" = { };
        "Git.Git" = { };
      };
    };
}
