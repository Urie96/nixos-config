{
  self,
  ...
}:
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
      ++ (with self.nixosModules; [ full ])
      ++ (with self.windowsModule; [
        common
        font
        herdr-app
      ]);

      my.mainUser.name = "urie";

      # Windows 侧的东西（字体、家目录文件、herdr-app）不由 nixos-rebuild
      # switch 做：switch 只把 `windows-activate` 装进 PATH，之后手动跑它。
      # 机制在 modules/windows/（windowsModule.common），这台机器装什么字体、
      # herdr-app 的 settings 在 modules/desktop/{font,herdr-app} 里。
      windows = {
        enable = true;

        # Windows 侧的 %USERPROFILE%，由 nix 声明（脚本不再运行时探测）。
        # 换 Windows 用户/换机器时改这里。
        home.directory = "/mnt/c/Users/urie9";
      };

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

      environment.systemPackages = [ inputs'.clan-core.packages.default ];

      system.stateVersion = "26.11";
    };
}
