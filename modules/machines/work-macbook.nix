{
  clan.inventory.machines.work-macbook.machineClass = "darwin";

  clan.machines.work-macbook =
    {
      config,
      inputs',
      lib,
      self,
      pkgs,
      ...
    }:
    let
      nur = inputs'.nur-packages.packages;
    in
    {
      imports = with self.darwinModules; [
        full
        disable-awdl
        work
        gitea-runner-work
        # 拉取式自动部署：这台不在局域网里，nixbot 推不进来，改成定时拉
        # cache.lubui.com 上的 desired-state 清单、比较、拉闭包并激活。
        pull-deploy
      ];

      nix.settings.substituters = lib.mkForce [
        "https://mirrors.ustc.edu.cn/nix-channels/store?priority=1"
        "https://cache.numtide.com?priority=2"
        "https://cache.lubui.com:8443?priority=3"
        "https://cache.nixos.org/"
      ];

      nix.linux-builder.enable = true;

      pullDeploy = {
        enable = true;
        machine = "work-macbook";
      };

      homebrew.casks = [ "feishu" ];

      # work Gitea 的 runner token 走 clan vars（generator 声明在
      # modules/services/gitea-runner-work.nix，和 devbox 共用一份）；
      # sops.secrets 由那个模块统一声明。admin key 只临时用着，
      # 之后可以换成 work-macbook 自己的机器 key。
      sops.age.keyFile = "/Users/${config.my.mainUser.name}/.config/sops/age/keys.txt";

      # `clan machines update` 不带机器名时跳过它，
      clan.core.deployment.requireExplicitUpdate = true;

      my.mainUser.name = "bytedance";
      system.defaults.NSGlobalDomain."com.apple.swipescrolldirection" = true;
      users.users.bytedance.openssh.authorizedKeys.keys = [
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMWZOsC6Mx+q9rNcK/EvY5/WIJ86BDJkd/V5i+6F3qZb yangrui.0@bytedance.com"
      ];

      launchd.user.agents.confetti = {
        serviceConfig = {
          StartCalendarInterval = [
            {
              Hour = 11;
              Minute = 55;
            }
            {
              Hour = 17;
              Minute = 55;
            }
            {
              Hour = 21;
              Minute = 29;
            }
          ];
          ProgramArguments = [
            "${nur.confetti}/bin/confetti"
          ];
        };
      };

      system.stateVersion = 5;
      nixpkgs.hostPlatform = "aarch64-darwin";
    };
}
