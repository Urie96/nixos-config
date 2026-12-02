{
  # 这台机器的 Windows 侧（WSL 里的 Windows）装哪些程序。属性名就是 winget
  # 的包 id，精确匹配，所以拼写必须和 manifest 一致（id 和 source 只能用
  # [A-Za-z0-9._+@-]，下面都满足）。
  #
  # 机制在独立仓库 nix-windows 的 modules/winget.nix 里（选项
  # `winget.packages.<id>`、read-back、卸载规则、提权），这里只写「有哪些」。
  #
  # read-back 是 `winget export` 的 JSON：id 出现在里面就算「已安装」。
  # 所以 plan/check 只回答「还在不在」，不回答版本 —— 版本由各程序自己更新，
  # apply 装的时候带 --no-upgrade，已装的不动。目录里删掉一行也不会当场
  # 卸载，要等 journal 证明这个包是本树装的才卸得掉；而 apply 成功后
  # journal 会记下整份清单（包括下面这些本来就已经装着的），所以第一次
  # apply 之后，删一行就等于卸掉那个程序 —— 这是「用 nix 管理」的另一半，
  # 不是意外。
  #
  # 这里一行都不写 scope：不传 --scope，由安装程序自己决定装进用户目录还是
  # Program Files，需要管理员权限时它自己弹 UAC。这样才不会踩到 winget 的
  # 坑 —— `--scope` 在 winget 眼里是「硬性要求」，manifest 里没写 Scope 的包
  # （比如 wez.wezterm）两个值都匹配不上，直接 0x8A150010 失败（bash 只看到
  # exit 16）。只有确实要强制某一级时才加，每个包单独写：
  #
  #   scope = "machine";  → --scope machine，并且 apply 时由 PowerShell 预先
  #                         提权，每个包一次 UAC
  #   scope = "user";     → --scope user，不提权
  #
  # 两者都不保证装到哪一级（hive 读不回来，export 只列包），而且 manifest 没
  # 声明 Scope 的包加上任何一个都会失败 —— 所以默认就是不加。
  flake.windowsModules.winget =
    { ... }:
    {
      winget.packages = {
        "7zip.7zip" = { };
        "Microsoft.PowerShell" = { };
        "Microsoft.PowerToys" = { };
        "Microsoft.VisualStudioCode" = { };
        "Autodesk.Fusion" = { };
        "Bambulab.Bambustudio" = { };
        "KiCad.KiCad" = { };
        "ViGEm.ViGEmBus" = { }; # 将手柄模拟成ps/xbox手柄
        # "NetEase.CloudMusic" = { };
        "Valve.Steam" = { };
        "EpicGames.EpicGamesLauncher" = { };
        # "LizardByte.Sunshine" = { };
        # "VirtualDesktop.Streamer" = { };
        "ALCPU.CoreTemp" = { };
        "MacType.MacType" = { };
        "Zen-Team.Zen-Browser" = { };
        # "Baidu.BaiduNetdisk" = { };
        # "Tencent.TIM" = { };
        # "Tencent.WeChat" = { };
        "Playnite.Playnite" = { };
        "xfangfang.Wiliwili" = { };
        "XBMCFoundation.Kodi" = { };
        "Git.Git" = { };
        "wez.wezterm" = { };
      };
    };
}
