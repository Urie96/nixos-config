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
  clan.inventory.machines.wsl.deploy.targetHost = "urie@192.168.2.136";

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

      # WSL 的 /init 会把 Windows 的 PATH 注入进来（wsl.conf 里的
      # [interop] appendWindowsPath），但这份 env 活不到 shell：nixos-wsl 用
      # shadow 的 login 起 logind 会话，login/PAM 会把环境重建成 NixOS 那一套。
      # 结果会话里既没有 /mnt/c/Windows/System32，也没有 WSL_INTEROP，
      # cmd.exe / reg.exe 只能写完整路径。
      # nixos-wsl 的 split-path（也在 extraInit 里）是拿会话自己的 $PATH 去拆，
      # 它看到的已经是空的（`WSLPATH=`），补不回来。所以这里显式补一条，
      # 用 mkAfter 排在 split-path 之后，免得刚补上就被它挪进 WSLPATH。
      #
      # 补进 PATH 之后也得写 `.exe`：Linux 查找可执行文件不做 PATHEXT 补全，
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
  # 热键仍在本仓库的 modules/desktop/{ahk,font,herdr-app,winget} 里，导出成
  # flake.windowsModules.*。
  flake.windowsHomeConfigurations.${windowsTree} =
    inputs.nix-windows.lib.mkWindowsHome {
      name = windowsTree;
      pkgs = windowsPkgs;
      flakeRev = self.rev or self.dirtyRev or "unknown";
      modules = with self.windowsModules; [
        ahk
        font
        herdr-app
        winget
      ] ++ [
        # C:\Users\urie9\.wslconfig：WSL 虚拟机本身的配置（INI），由 Windows 侧
        # 的 wsl.exe 在启动 VM 时读，跟 Linux 发行版里的任何文件无关。渲染成
        # home.file 资源（不是 activation 的一部分），所以 plan/check 能 diff 出
        # 漂移，改完要在 PowerShell 里 `wsl --shutdown` 才生效。INI 的渲染规则
        # 在 nix-windows 的 modules/wslconfig.nix：值不加引号、布尔小写、列表
        # 逗号分隔、行尾 CRLF。
        {
          wsl.config.wsl2.networkingMode = "mirrored";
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
