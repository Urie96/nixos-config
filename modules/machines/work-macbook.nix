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
        # 这台机（原生 aarch64-darwin，公司内网）是 devbox 的远端 builder：
        # 往 root 的 authorized_keys 里加一条 restrict + `nix-daemon --stdio`
        # 的 key（就是 nix-builders-client-work 那套 `nix-builder-ssh` 生成器的公钥）。
        # devbox 侧的 nix.buildMachines 见 modules/system/nix-builders.nix
        # 的 flake.sysModules.nix-builders-client-work（hostName 是 /etc/hosts 里的
        # `work-macbook`，本文件不管地址）。
        nix-builders-builder-work
        # 拉取式自动部署：这台不在局域网里，nixbot 推不进来，改成定时拉
        # cache.lubui.com 上的 desired-state 清单、比较、拉闭包并激活。
        pull-deploy
        # 开发机直连 bjev.bytedance.net 被服务端按源 IP 拦，这台 Mac 的源 IP 是
        # 放行的，所以在 8443 上起 haproxy 给它做 TCP 透传（80/443 入站被网络拦，
        # 详见该文件头部）。
        bjev-proxy
      ];

      nix.settings.substituters = lib.mkForce [
        "https://mirrors.ustc.edu.cn/nix-channels/store?priority=1"
        "https://cache.numtide.com?priority=2"
        "https://cache.lubui.com:8443?priority=3"
        "https://cache.nixos.org/"
      ];

      nix.linux-builder.enable = true;

      # 公司网络不放 22 端口的入站（devbox 连不到这台机的 22），所以额外起一个
      # 我们自己能声明的 sshd，只监听 2222。2222 是全仓库的约定值：devbox 的
      # nix.buildMachines（modules/system/nix-builders.nix）用的是 URI 里的
      # 端口，你自己 SSH 用的 `Host work-macbook`（modules/features/ssh/ssh.nix）
      # 是另一个副本，两边不共享常量，改的时候三处一起改。
      #
      # 为什么不改苹果自带那个：端口写死在
      # /System/Library/LaunchDaemons/ssh.plist 的 SockServiceName 里（系统卷 SIP
      # 保护，改不了），而且它是 launchd 传 socket 的 inetd 模式（`sshd -i`），
      # sshd_config 里的 `Port` 对它也不生效。
      #
      # 这里起的是一个普通的 `sshd -D -p 2222`：配置还是 /etc/ssh/sshd_config
      # （主机 key、nix-darwin 的 AuthorizedKeysCommand drop-in 全都照旧），所以
      # builder key（nix-builders-builder-work）和 nixbot 部署 key 都能直接用；
      # 22 那边保持原样（家里/别的网络还能连）。
      launchd.daemons.sshd-work.serviceConfig = {
        ProgramArguments = [
          "/usr/sbin/sshd"
          "-D"
          "-p"
          "2222"
          # 默认 PidFile 是 /var/run/sshd.pid，和苹果那个分开，避免互相覆盖。
          "-o"
          "PidFile=/var/run/sshd-work.pid"
        ];
        KeepAlive = true;
        RunAtLoad = true;
        StandardErrorPath = "/var/log/sshd-work.log";
        StandardOutPath = "/var/log/sshd-work.log";
      };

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
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEtYG57OfT8sVAQxPbWFZeXbMavOSj2utahzrET3om6s yangrui.0@bytedance.com"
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
