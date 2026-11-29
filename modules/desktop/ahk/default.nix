{
  # Windows 侧（WSL）的 AutoHotkey 热键：非终端窗口里 Win+a/c/t/v/w/x → Ctrl+同键，
  # 终端窗口里不映射。脚本本体在 ./keymap.ahk，怎么判断终端、怎么加名单写在
  # 脚本开头的注释里。
  #
  # 三件事都只是资源，由 `nix run .#nix-windows -- apply` 写：
  #   - home.file → %USERPROFILE%\.ahk\keymap.ahk
  #   - 该文件的 onChange → 重写之后重启 AutoHotkey，让新热键立刻生效
  #   - registry  → HKCU\...\Run 里一条自启项，登录后拉起脚本
  #
  # Run 键支持 REG_EXPAND_SZ，所以这里用 %LOCALAPPDATA% / %USERPROFILE% 而不写死
  # C:\Users\urie9。AutoHotkey 本身就是这台机器的 winget 清单里装的（user 范围，
  # modules/desktop/winget.nix），exe 固定在 %LOCALAPPDATA%\Programs\AutoHotkey\v2
  # —— 这是 AutoHotkey 用户级安装的路径，升级也不变。想关掉自启就删掉下面那条
  # registry，apply 会把这条记录过的值删掉（不会碰别的自启项）。
  flake.windowsModules.ahk =
    { pkgs, ... }:
    {
      winget.packages."AutoHotkey.AutoHotkey" = { };

      # home.file.".ahk/keymap.ahk" = {
      #   source = ./keymap.ahk;
      #
      #   # onChange 只在 keymap.ahk 真的被重写过时跑：内容在位就不跑，plan/check
      #   # 也不跑。所以「改了脚本 → apply」会顺便把新脚本挂上去，不用再手动重启。
      #   onChange = pkgs.writeShellScript "ahk-keymap-reload" ''
      #     # 旧实例先杀掉。没在跑（没登录过、被手动退过）也照样往下走：apply 的
      #     # 语义是「让 Windows 侧变成配置描述的样子」，不是「重启正在跑的东西」。
      #     taskkill.exe /IM AutoHotkey64.exe /F >/dev/null 2>&1 || true
      #
      #     # 用 Start-Process 而不是直接跑 exe：从 WSL 直接启动 GUI 程序时，那个
      #     # 进程的生命周期挂在 WSL 的 interop 上，runner 一退出就没了。
      #     ps=''${NIX_WINDOWS_POWERSHELL:-$NIX_WINDOWS_SYSTEM32/WindowsPowerShell/v1.0/powershell.exe}
      #     "$ps" -NoProfile -NonInteractive -Command "
      #       \$exe = Join-Path \$env:LOCALAPPDATA 'Programs\AutoHotkey\v2\AutoHotkey64.exe'
      #       \$script = Join-Path \$env:USERPROFILE '.ahk\keymap.ahk'
      #       Start-Process -FilePath \$exe -ArgumentList ('\"' + \$script + '\"')
      #     "
      #   '';
      # };

      registry."HKCU\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Run" = {
        "ahk-keymap" = {
          expand = "\"%LOCALAPPDATA%\\Programs\\AutoHotkey\\v2\\AutoHotkey64.exe\" \"%USERPROFILE%\\.ahk\\keymap.ahk\"";
        };
      };
    };
}
