{ self, ... }:
{
  # devbox 在 clan 眼里是一台「假机器」：它自己不是 NixOS/darwin，但 clan 的 vars
  # 需要一台机器承载 generator 元数据（machineClass 只有 nixos/darwin）。假机器只
  # 负责生成/授权，永不构建、永不部署（护栏见 modules/features/clan-vars.nix）。
  #
  # 这里不需要重复任何 generator：它们和 NixOS 上的写法一样，直接写在消费它的
  # sysModule 里（modules/services/{niks3-work,harmonia,gitea-runner-work}.nix、
  # modules/system/nix-access-token.nix），本文件只声明「devbox 是假机器」以及
  # 从哪个 perSystem 配置里读那些声明。
  flake.clanVarsOnlyMachines.devbox.clan.core.vars.generators =
    self.legacyPackages.x86_64-linux.systemConfigs.devbox.config.clan.core.vars.generators;

  perSystem =
    {
      mkSystemManagerConfig,
      ...
    }:
    {
      legacyPackages.systemConfigs.devbox = mkSystemManagerConfig {
        modules =
          (with self.sysModules; [
            full
            sops
            work
            gitea-work
            # 下面四个是 devbox 的服务；每个 secret 的 generator 就写在对应服务
            # 模块里（harmonia → nix-sign，niks3-work → niks3，
            # gitea-runner-work → gitea token，nix-access-token → github token），
            # 上面那台假机器会把它们搬进 clan（见 modules/features/clan-vars.nix）。
            harmonia
            gitea-runner-work
            niks3-work
            nix-access-token
            # 定时从 cache.lubui.com 拉 desired-state 清单并切换（见下面 pullDeploy）
            pull-deploy
          ])
          ++ [
            (
              {
                config,
                pkgs,
                lib,
                ...
              }:
              let
                # 内网出口代理：runner 从 github 拉 action 仓库超时，要让 runner 进程
                # （以及它 fork 出去的 git/node）走这个代理。
                proxy = "http://sys-proxy-rd-relay.byted.org:8118";
                no_proxy = "10.37.107.28,localhost,127.0.0.1,.byted.org,.bytedance.net";
              in
              {
                my.mainUser.name = "yangrui.0";

                # 普通交互账号 guest：只给人登录用，不给 sudo。密码是 SHA-512
                # crypt 的 hash（`read -rs p && printf '%s\n' "$p" | openssl
                # passwd -6 -stdin` 生成）。hash 会进 /nix/store，本机所有用户
                # 可读，所以按「可离线爆破」的前提用。uid/gid 显式钉住，避免
                # 以后新增用户时自动分配漂移。
                users.groups.guest.gid = 1002;
                users.users.guest = {
                  isNormalUser = true;
                  uid = 1002;
                  home = "/home/guest";
                  group = "guest";
                  hashedPassword = "$6$oPrDZ1UVM89Qr6vr$3gu6yzNDSpfwzRcD/qdijfm.Uhsuel44ojZM7xb5U9YVuFwVYhK8aQN5CyKtGWjXf3.20ebidpzDDe1wZOp3/1";
                };

                nix.settings.substituters = lib.mkForce [
                  "https://mirrors.ustc.edu.cn/nix-channels/store?priority=1"
                  "https://cache.numtide.com?priority=2"
                  "https://cache.lubui.com:8443?priority=3"
                  "https://cache.nixos.org/"
                ];

                # 拉取式自动部署（没有公网 IP，nixbot 推不进来）：定时拉
                # cache.lubui.com 上的 desired-state 清单，和当前
                # /nix/var/nix/gcroots/system-manager-current 比较，不一致就拉闭包
                # 并激活。见 modules/features/pull-deploy.nix。
                pullDeploy = {
                  enable = true;
                  machine = "devbox";
                };

                # devbox 的 clan vars secret 直接从 generator 声明算（不看 vars/ 目录）：
                # owner/group/mode 也从 files.<file> 里取。声明了但没 generate / 没被
                # clan vars fix 加进 recipient 时，sops-nix 会在 eval 阶段直接报错。
                sops.secrets = self.lib.clanVars.sopsSecretsFor "devbox" config.clan.core.vars.generators;

                # fish 交互式 shell 同样走这个代理。写在这里而不是 modules/wrappers/fish：
                # `flake.wrappers.fish` 是所有机器共用的包，而 system config 里的
                # `wrappers.fish` 是一个完整的 wrapper 子模块，features/fish.nix 又把
                # 登录 shell 设成 config.wrappers.fish.wrapper，所以在机器模块里追加配置
                # 只影响这台机器。
                wrappers.fish.interactiveShellInit = ''
                  set -gx http_proxy ${proxy}
                  set -gx https_proxy ${proxy}
                  set -gx no_proxy ${no_proxy}
                '';
                hm.programs.ssh.settings."code.byted.org" = {
                  IdentityFile = "~/.ssh/id_ed25519";
                  IdentitiesOnly = "yes";
                  User = "git";
                };

                sops = {
                  # 所有 secret 都是 clan vars（vars/…/secret，见下面的 sops.secrets），
                  # devbox 是这些文件的 recipient，所以只需要一把能解密它们的 key：
                  # 自己的机器 key（已经投好），不再需要 admin key。
                  #
                  # 机器 key 从哪来：在 clan 眼里 devbox 是一个（假）NixOS 机器
                  # （generator 由各消费模块声明），第一次
                  # `clan vars set/generate devbox` 会写出
                  #   sops/machines/devbox/key.json     公钥（recipient）
                  #   sops/secrets/devbox-age.key       私钥（只加密给 admin，作为备份）
                  #
                  # 路径用上 clan 的约定（`clan.core.vars.sops.secretUploadDirectory`
                  # 默认 /var/lib/sops-nix），和真 clan 机器（work-macbook 等）一致；
                  # 区别只是真机器能用 `clan vars upload` 自动推，system-manager 只能
                  # 手工投（任意一台能读到 sops/secrets/devbox-age.key 的机器）：
                  #   sops -d sops/secrets/devbox-age.key/secret |
                  #     ssh devbox 'sudo install -D -m0400 /dev/stdin /var/lib/sops-nix/key.txt'
                  # 换机器 / 重装后重做这一步即可（公钥不变，不需要重加密任何 secret）。
                  age.keyFile = "/var/lib/sops-nix/key.txt";
                };

                # nix-daemon 的 /etc/systemd/system/nix-daemon.service 是官方安装脚本放的
                # 符号链接（→ /nix/var/nix/profiles/default/...），仓库不接管这个 unit 文件，
                # 只加一个 drop-in 覆盖它的环境变量：
                #
                #   · 不用 systemd.services.nix-daemon：那会让 system-manager 试图自己写
                #     /etc/systemd/system/nix-daemon.service，而 etc 激活对「已存在且非
                #     system-manager 管理的文件」只会 warn 然后跳过（.wants/.requires 例外），
                #     结果 unit 没被接管、drop-in 也没生成。
                #   · replaceExisting 必须为 true：这份 override.conf 目前是手写的，不置位
                #     同样只会 warn 跳过；旧文件会被备份成
                #     override.conf.system-manager-backup（systemd 不读非 *.conf，无副作用）。
                environment.etc."systemd/system/nix-daemon.service.d/override.conf" = {
                  replaceExisting = true;
                  text = ''
                    [Service]
                    Environment=http_proxy=${proxy}
                    Environment=https_proxy=${proxy}
                    Environment=no_proxy=${no_proxy}
                  '';
                };
              }
            )
          ];
      };
    };
}
