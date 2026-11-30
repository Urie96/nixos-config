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

      # sops 的 key 用 work-macbook 自己的机器 key（不再是 admin key）：
      #
      #   · 它要解的 secret 全是 clan vars（gitea runner token、GitHub PAT），
      #     「clanCore/vars/secret/sops」会给这台机器自动声明成 sops.secrets，
      #     而这两个 var 文件的 recipient 里已经有 work-macbook 的公钥
      #     （sops/machines/work-macbook/key.json）—— `clan vars fix work-macbook`
      #     可以随时相齐。
      #   · 私钥备份在仓库里：sops/secrets/work-macbook-age.key（只加密给 admin）。
      #   · 路径不写：clan 的 vars/sops 模块发现上面那个备份存在时，默认就是
      #     「/var/lib/sops-nix/key.txt」（和 `clan vars upload` 上传的位置一致）。
      #
      # 首次迁移（在本机跑，admin key 可用）：
      #   sops -d sops/secrets/work-macbook-age.key/secret > /tmp/work-macbook.key
      #   scp /tmp/work-macbook.key <mac>:/tmp/ && rm /tmp/work-macbook.key
      #   ssh <mac> 'sudo install -D -m0400 -o root -g wheel /tmp/work-macbook.key /var/lib/sops-nix/key.txt && rm /tmp/work-macbook.key'
      # 之后上 Mac 执行 darwin-rebuild switch（sops-install-secrets 会用那把 key 解密），
      # 确认无误就可以删掉 Mac 上的 admin key：
      #   sudo rm /Users/${config.my.mainUser.name}/.config/sops/age/keys.txt
      #
      # 注意：key 必须先投放到位再 switch，否则 activation 里的 sops-install-secrets
      # 解不出 secret，/run/secrets/rendered/gitea-runner-token.env 缺失 → runner 起不来。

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
