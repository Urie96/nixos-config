{
  self,
  ...
}:
{
  # Windows 上的 WSL2 发行版。没有可部署的 SSH 目标：进 WSL 后自己
  # `nixos-rebuild switch --flake .#wsl`（需要先 `git add` 这个文件）。
  clan.machines.wsl =
    {
      config,
      inputs',
      lib,
      ...
    }:
    {
      imports = [
        # nixos-wsl 负责 WSL 专有的东西：关掉内核/initrd/bootloader、/bin/sh、
        # /etc/wsl.conf、WSLg 的 X11 socket、Windows 驱动库等。
        self.inputs.nixos-wsl.nixosModules.default
      ]
      ++ (with self.nixosModules; [
        full
      ]);

      my.mainUser.name = "urie";

      wsl = {
        enable = true;
        # user.nix 把 urie 钉在 uid 1000，而 nixos-wsl 会按 defaultUser 建一个
        # uid 1000 的用户（默认叫 "nixos"），两边不统一会撞 uid。跟着主用户走。
        defaultUser = config.my.mainUser.name;
      };

      # WSL 自己生成 /etc/resolv.conf（上游是 Windows 侧那个会变的虚拟网关）。
      # 但 srvos 的 common 打开 networking.useNetworkd，nixpkgs 的 networkd 模块
      # 顺手把 services.resolved 设成默认开启，两者同时管 resolv.conf 会触发
      # nixos-wsl 的 assertion；而且这里没有 networkd 的 .network 文件，resolved
      # 拿不到上游 DNS。让 WSL 继续管 resolv.conf，关掉 resolved。
      services.resolved.enable = lib.mkForce false;

      # WSL 没有 machines/wsl/hardware-configuration.nix（不需要 disko/硬件探测），
      # 平台得自己钉住。ARM 版 Windows 上的 WSL 要改成 aarch64-linux。
      nixpkgs.hostPlatform = "x86_64-linux";

      environment.systemPackages = [ inputs'.clan-core.packages.default ];

      system.stateVersion = "26.11";
    };
}
