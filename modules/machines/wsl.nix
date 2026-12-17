{
  self,
  inputs,
  ...
}:
let
  # Windows 侧那条树的身份：`<Windows 用户名>@<主机名>`。用户名/主机名只在这
  # 里出现一次，树的其余部分（%USERPROFILE%、%LOCALAPPDATA%、注册表路径）都
  # 由它推出来。
  windowsTree = "urie9@wsl";
  windowsPkgs = inputs.nixpkgs.legacyPackages.x86_64-linux;
in
{
  clan.inventory.machines.wsl.deploy.targetHost = "urie@192.168.2.13";

  # Windows 上的 WSL2 发行版。没有可部署的 SSH 目标：进 WSL 后自己
  # `nixos-rebuild switch --flake .#wsl`（需要先 `git add` 这个文件）。
  clan.machines.wsl =
    {
      config,
      inputs',
      lib,
      pkgs,
      ...
    }:
    {
      imports = [
        # nixos-wsl 负责 WSL 专有的东西：关掉内核/initrd/bootloader、/bin/sh、
        # /etc/wsl.conf、WSLg 的 X11 socket、Windows 驱动库等。
        self.inputs.nixos-wsl.nixosModules.default
      ]
      ++ (with self.nixosModules; [ full ]);

      clan.core.deployment.requireExplicitUpdate = true;

      my.mainUser.name = "urie";

      wsl = {
        enable = true;
        # user.nix 把 urie 钉在 uid 1000，而 nixos-wsl 会按 defaultUser 建一个
        # uid 1000 的用户（默认叫 "nixos"），两边不统一会撞 uid。跟着主用户走。
        defaultUser = config.my.mainUser.name;

        # 不要 WSL 自动把 Windows 的 PATH 注入进来（下面自己补一条）。
        # includePath 是 nixos-wsl 侧的一半：split-path 把 $PATH 里 /mnt 开头的
        # 拆进 WSLPATH，开启时再原样塞回 PATH。两边一起关，PATH 只由本文件决定。
        interop.includePath = false;
        wslConf.interop.appendWindowsPath = false;
      };

      # eth0 的地址和默认路由是 WSL 自己配的（NAT 模式下由 Windows 侧的 DHCP
      # helper 下发，nixos-wsl 因此关掉了 dhcpcd，它没有标准 DHCP 服务可租）。
      # 而 srvos 的 common 和 clan 的 recommendedDefaults 都把 networking.useNetworkd
      # 设成默认开启，nixpkgs 会给所有以太网口生成 99-ethernet-default-dhcp.network。
      # networkd 一旦接管 eth0，就按 KeepConfiguration=no 把 WSL 配好的地址/路由
      # 清掉，再自己去发 DHCP discover，但那个 helper 不响应 —— 于是 eth0 只剩
      # IPv6 link-local，`ip a` 里没有 IPv4，整台机器断网。
      # 退回 legacy networking：没有 dhcpcd、也没有 networkd 管接口，WSL 的配置
      # 原样保留（systemd-networkd / systemd-resolved 也就都不会被默认打开）。
      networking.useNetworkd = lib.mkForce false;

      # WSL 没有 machines/wsl/hardware-configuration.nix（不需要 disko/硬件探测），
      # 平台得自己钉住。ARM 版 Windows 上的 WSL 要改成 aarch64-linux。
      nixpkgs.hostPlatform = "x86_64-linux";

      # 显式补一条 Windows 目录，替代 WSL 的自动注入（上面已经关掉）。
      #
      # 关掉的理由有两层：
      # 1. 自动注入只到得了 `/init` 直接 exec 的那个进程。走 systemd 的会话
      #    （sshd、login、systemd --user → herdr-core → fish）拿到的 env 来自
      #    PID 1，而 PID 1 的 PATH 里一条 /mnt 都没有（WSL 只翻译给会话进程，
      #    不给开机进程）。同一台机器上就有两种 PATH，取决于你怎么进。
      # 2. 那份 PATH 本身是脏的：Windows 侧的 PATH 把 System32 写了两遍
      #    （C:\Windows\system32 和 C:\WINDOWS\system32），NTFS 不区分大小写
      #    而 Linux 区分，WSL 又逐条原样翻译，于是 PATH 里出现三个指向同一个
      #    inode 的 reg.exe，整条 PATH 49 条。
      #
      # 代价：Windows 侧其它 bin（winget、scoop shims、npm 全局等）不在 PATH
      # 上了，要用就写全路径，例如
      #   '/mnt/c/Users/urie9/AppData/Local/Microsoft/WindowsApps/winget.exe'
      #
      # 用 mkAfter 是为了排在 nixos-wsl 的 split-path 那行之后（它也从 extraInit
      # 注入），免得补进去的目录立刻被它挪进 WSLPATH。
      #
      # 补进 PATH 之后也仍然要写 `.exe`：Linux 查找可执行文件不做 PATHEXT 补全，
      # `reg` 找的是名字叫 reg 的文件，不是 reg.exe（binfmt 只认文件魔数）。
      environment.extraInit = lib.mkAfter ''
        export PATH="/mnt/c/Windows/System32:$PATH"
      '';

      environment.systemPackages = [ inputs'.clan-core.packages.default ];

      system.stateVersion = "26.11";
    };

  # ── Windows 侧 ─────────────────────────────────────────────────────────────
  # Windows 家目录/注册表/字体不由 nixos-rebuild switch 写：activation 是
  # root，往 Windows 家目录里以 root 写文件会把属主变成管理员，而且 WSL 的
  # interop 在 systemd 里不保证可用。所以这里只产出一棵树和一个命令：
  #
  #   nix run .#nix-windows -- plan    # 只读，看差异
  #   nix run .#nix-windows -- apply   # 写入，并记 journal
  #   nix run .#nix-windows -- check   # 有漂移就退出 1
  #
  # 机制（选项、runner、journal）在独立仓库 nix-windows；这台机器装什么
  # 字体、herdr-app 的 settings/keys、Windows 侧哪些程序（winget）、AutoHotkey
  # 热键、wezterm 的 lua 仍在本仓库的 modules/desktop/{ahk,herdr-app,winget}、modules/system/fonts.nix
  # （字体在跨 class 的那个文件里）与 modules/features/wezterm
  # 里，导出成 flake.windowsModules.*。
  #
  # homeManager 把 Home Manager 实例注入这棵树：nix-windows 只求值一次 HM，把
  # 各 windowsModules 声明的 homeManager.modules 生成的 home.file 写成 Windows
  # 家目录里的普通 file 资源（plan/check/journal 全部照旧）。它必须是本仓库的
  # 这一份（nixpkgs 已 follows），否则生成文件的 store path 会和 cmp 比较的
  # 那一份不同。
  flake.windowsHomeConfigurations.${windowsTree} = inputs.nix-windows.lib.mkWindowsHome {
    name = windowsTree;
    pkgs = windowsPkgs;
    flakeRev = self.rev or self.dirtyRev or "unknown";
    homeManager = inputs.home-manager;
    modules =
      with self.windowsModules;
      [
        ahk
        font
        herdr-app
        winget
        wezterm
      ]
      ++ [
        # 树的身份/全局取值，不属于某个功能模块。
        #
        # homeManager.stateVersion 是 Home Manager 自己的 stateVersion（决定它
        # 各模块生成什么默认值），和 NixOS 的 system.stateVersion 无关；这里和
        # 主用户 HM 保持一致。
        {
          homeManager.stateVersion = "26.05";
        }

        # C:\Users\urie9\.wslconfig：WSL 虚拟机本身的配置（INI），由 Windows 侧
        # 的 wsl.exe 在启动 VM 时读，跟 Linux 发行版里的任何文件无关。渲染成
        # home.file 资源（不是 activation 的一部分），所以 plan/check 能 diff 出
        # 漂移，改完要在 PowerShell 里 `wsl --shutdown` 才生效。INI 的渲染规则
        # 在 nix-windows 的 modules/wslconfig.nix：值不加引号、布尔小写、列表
        # 逗号分隔、行尾 CRLF。
        {
          wsl.config = {
            wsl2.networkingMode = "mirrored";

            # 发行版本身的寿命。默认 15000ms：最后一个 Windows 侧 wsl.exe
            # 会话（开着的终端窗口）结束后 15 秒，WSL 直接对 guest 下发
            # poweroff，systemd 走下电流程。日志里能看见这条路径：
            #   WSL (poweroff) ERROR: execlp(systemctl poweroff) failed 2
            #   InitTerminateInstanceInternal: ... calling reboot(RB_POWER_OFF)
            # 后果是这台机器的 sshd 跟着关机：关掉那个终端，进来和已经在的
            # SSH 连接都会断。里面的 systemd 服务、loginctl enable-linger
            # 都不算「活着」，WSL 只数 Windows 侧的客户端会话，SSH 连接不算。
            # -1 关掉自动关机。注意它的作用方向只有「不关」，不负责启动：
            # Windows 重启或 wsl --shutdown 之后发行版仍是 Stopped，sshd 也
            # 不在监听，要在 Windows 侧另配一个 logon 起的持有进程。
            general.instanceIdleTimeout = -1;
          };
        }
      ];
  };

  # 机器范围（HKLM）的树：现在只有骨架，没有任何资源。写 HKLM 需要 stage 到
  # %ProgramFiles% 再提权一次，那部分还没实现；先把 eval 形态和 scope 断言
  # 钉住，以后往里加资源不用改结构。
  flake.windowsConfigurations.wsl = inputs.nix-windows.lib.mkWindows {
    name = "wsl";
    pkgs = windowsPkgs;
    flakeRev = self.rev or self.dirtyRev or "unknown";
  };

  flake.packages.x86_64-linux.nix-windows =
    self.windowsHomeConfigurations.${windowsTree}.config.system.build.deploy;
}
