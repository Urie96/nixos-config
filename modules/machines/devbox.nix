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
      lib,
      mkSystemManagerConfig,
      system,
      ...
    }:
    let
      devboxConfig = mkSystemManagerConfig {
        modules =
          (with self.sysModules; [
            # nixpkgs 的 NixOS 模块（gitea / gitea-runner / harmonia / postgresql /
            # mysql）只在 modules/common/nixos-upstream.nix 里 import 一次，这里挂给
            # 本机；下面各服务模块只写自己的配置，不再各自 import 上游模块。
            nixos-upstream
            full
            # vdirsyncer / khal / khard / todoman 走 Home Manager
            pim
            # himalaya / mbsync / msmtp / notmuch 走 Home Manager
            email
            sops
            work
            gitea-work
            # rea（逆向工程 CLI + MCP + Ghidra 引擎），见 modules/features/rea.nix
            rea
            # 下面这些是 devbox 的服务；每个 secret 的 generator 就写在对应服务
            # 模块里（harmonia → nix-sign，niks3-work → niks3，
            # gitea-runner-work → gitea token，nix-access-token → github token），
            # 上面那台假机器会把它们搬进 clan（见 modules/features/clan-vars.nix）。
            harmonia
            gitea-runner-work
            niks3-work
            nix-access-token
            # nixbot：本机自建 CI（目前只起服务，forge 还没接，见
            # modules/services/nixbot/default.nix 的 flake.sysModules.nixbot）。
            nixbot
            # 远端 builder：aarch64-darwin 派给 work-macbook（nix-builder-ssh 那把
            # 共享 key 也在这里声明，所以假机器会把它算进 devbox 的 vars）。
            nix-builders-client-work
            # 定时从 cache.lubui.com 拉 desired-state 清单并切换（见下面 pullDeploy）
            pull-deploy
            # 记忆服务（hindsight-api + postgres 里的 pgvector 库，见
            # modules/services/hindsight.nix）：只监听 127.0.0.1:8888。
            # hindsight
            pots-work
            # rbw-agent systemd user socket + 开机解锁（方案 B），见
            # modules/features/rbw-headless.nix
            rbw-headless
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
                  # 每天中国时间早上 6:00 触发（杨锐 2026-12-26 要求；之前是
                  # intervalMinutes = 1440，一天一次但从上次激活算起，时间会漂）。
                  # 本机时区 Asia/Shanghai，OnCalendar 按本地时区解释。
                  onCalendar = "*-*-* 06:00:00";
                };

                # devbox 的 clan vars secret 直接从 generator 声明算（不看 vars/ 目录）：
                # owner/group/mode 也从 files.<file> 里取。声明了但没 generate / 没被
                # clan vars fix 加进 recipient 时，sops-nix 会在 eval 阶段直接报错。
                sops.secrets = self.lib.clanVars.sopsSecretsFor "devbox" config.clan.core.vars.generators;

                # fish 交互式 shell 同样走这个代理。写在这里而不是 modules/features/fish：
                # `flake.homeModules.fish` 是所有机器共用的配置，所以在机器模块里追加
                # 只影响这台机器。
                hm.programs.fish.interactiveShellInit = ''
                  set -gx http_proxy ${proxy}
                  set -gx https_proxy ${proxy}
                  set -gx no_proxy ${no_proxy}
                '';
                # pots 要访问外网（模型 API 等），devbox 没有直连出口，和
                # gitea-runner-work 一样走内网代理；no_proxy 里那几项是内网域名，
                # 不能走代理。
                hm.systemd.user.services.pots.Service.Environment = [
                  "http_proxy=${proxy}"
                  "https_proxy=${proxy}"
                  "no_proxy=${no_proxy}"
                ];

                # 内网 npm 包（bnpm.byted.org）不进 nixpkgs，用 npm 全局装 + 每天一个
                # user timer 更新，顺便把包自带的 skill 链到 ~/.agents/skills/bytedcli。
                # 脚本本体在 ./devbox/npm-globals-update.sh（普通 bash，方便直接看 / 试）。
                # 全局前缀是 ~/.npmrc 的 prefix（~/.npm-global，由 HM 在
                # modules/home/home.nix 里声明），所以包目录就是 `npm root -g` 下面，
                # 路径稳定。
                #
                # 首次要手动跑一次：systemctl --user start npm-globals
                hm.systemd.user.services.npm-globals = {
                  Unit = {
                    Description = "Update global npm packages and link their agent skills";
                    # bnpm.byted.org 是内网直连，不用代理（pots 那类要外网的才设）。
                    After = [ "network-online.target" ];
                    Wants = [ "network-online.target" ];
                  };
                  Service = {
                    Type = "oneshot";
                    # writeShellApplication 只提供两样东西：runtimeInputs 变成 PATH
                    # （node/npm 不在 user manager 的 PATH 里），以及
                    # `set -euo pipefail`。脚本逻辑全在那个 .sh 里。
                    ExecStart = pkgs.writeShellApplication {
                      name = "npm-globals-update";
                      runtimeInputs = [
                        pkgs.coreutils
                        pkgs.nodejs
                      ];
                      text = builtins.readFile ./devbox/npm-globals-update.sh;
                    };
                    # 失败就到此为止（journal 里有输出），等下一个周期重试；
                    # 内网依赖偶发失败时连续 Restart 没意义。
                    TimeoutStartSec = "30min";
                  };
                };

                hm.systemd.user.timers.npm-globals = {
                  Unit.Description = "Daily update of global npm packages";
                  Timer = {
                    OnCalendar = "daily";
                    # 随机延迟 + 补跑：避免重启后同一秒挤在一起；关机期间错过的周期
                    # 开机后补一次（install 和建链都幂等）。
                    RandomizedDelaySec = "1h";
                    Persistent = true;
                  };
                  Install.WantedBy = [ "timers.target" ];
                };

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

                # nix-daemon 像 NixOS 那样由 system-manager 接管（unit 内容和版本都跟着
                # nix.package 走，不再是官方安装脚本留下的 2.x 旧 unit）：
                #
                #   · nix 包自带 lib/systemd/system/nix-daemon.{service,socket}，
                #     systemd.packages 会把它们链进来；
                #   · 同时又定义了 systemd.services/sockets.nix-daemon，于是 system-manager
                #     不覆盖包里那份 unit，而是生成 nix-daemon.{service,socket}.d/
                #     overrides.conf 叠加（见 system-manager 的 nix/modules/systemd.nix）。
                #
                # 前置条件（一次性手工操作）：/etc/systemd/system/nix-daemon.{service,socket}
                # 是官方安装脚本放的符号链接，etc 激活对「已存在且非本工具管理的文件」只会
                # warn 然后跳过（crates/system-manager-engine/src/activate/etc_files.rs），
                # 所以必须先删掉：
                #   sudo rm /etc/systemd/system/nix-daemon.{service,socket}
                # sockets.target.wants/ 之类的依赖目录是例外，会被自动接管。
                systemd.packages = [ config.nix.package ];
                systemd.sockets.nix-daemon.wantedBy = [ "sockets.target" ];
                # inotify 上限：内核默认 fs.inotify.max_user_watches = 8192 太小，
                # rust-analyzer 单个进程就能占 6000+，于是 vite 启动时连
                # vite.config.ts 都 watch 不上，报 ENOSPC。system-manager 没有
                # boot.kernel.sysctl，所以写 /etc/sysctl.d（开机由 systemd-sysctl
                # 应用）+ 一个 oneshot 服务在激活时立即应用。
                environment.etc."sysctl.d/99-inotify.conf".text = ''
                  fs.inotify.max_user_watches = 524288
                  fs.inotify.max_user_instances = 1024
                '';
                systemd.services.sysctl-inotify = {
                  description = "Apply inotify sysctl limits";
                  wantedBy = [ "multi-user.target" ];
                  restartTriggers = [
                    config.environment.etc."sysctl.d/99-inotify.conf".source
                  ];
                  serviceConfig = {
                    Type = "oneshot";
                    RemainAfterExit = true;
                    ExecStart = "${pkgs.procps}/bin/sysctl -p ${
                      config.environment.etc."sysctl.d/99-inotify.conf".source
                    }";
                  };
                };

                systemd.services.nix-daemon = {
                  # 进 services.json 的只有我们这份 overrides.conf，而它带 X-Restart-Triggers
                  # → nix 版本或 nix.conf 变化时 system-manager 才会 reload-or-restart。
                  # 包里那份 unit 的 store path 变了 system-manager 是看不见的，所以这里
                  # 显式把两者都列为触发器。
                  restartTriggers = [
                    config.nix.package
                    config.environment.etc."nix/nix.conf".source
                  ];
                  environment = {
                    http_proxy = proxy;
                    https_proxy = proxy;
                    no_proxy = no_proxy;
                  };

                  # 远程 builder（/etc/nix/machines → work-macbook:2222）是 nix-daemon
                  # 自己去连的：nix 2.36 的 ssh-ng 直接 exec `ssh`。
                  #
                  # system-manager 会把每个 unit 的 PATH 换成自己的 defaultPath
                  # （coreutils/findutils/gnugrep/gnused/systemd-minimal，见
                  # system-manager 的 nix/modules/systemd.nix），里面没有 openssh，
                  # 于是 aarch64-darwin 的构建报：
                  #
                  #   cannot build on 'ssh-ng://root@work-macbook:2222':
                  #     could not start program "ssh"
                  #   Failed to find a machine for remote build!  (platform mismatch)
                  #
                  # 注意 PATH 被覆盖后连 Debian 的 /usr/bin/ssh 也看不到，所以必须
                  # 显式加进这个 unit 的 path（不能靠宿主装 openssh-client）。
                  path = [ pkgs.openssh ];
                };
              }
            )
          ];
      };
    in
    {
      # 只在 x86_64-linux 暴露：devbox 本来就是 x86_64-linux 的机器，而 system-manager
      # 在非本机 system 的 perSystem 实例里求值时，Home Manager 拿到的 self' / inputs'
      # 不是 per-system 视图（它们来自 flake 模块参数），于是任何 `self'.packages.<包>`
      # 都会报 `attribute 'pi-durable-bot' missing`（devbox 装了 pots）。
      #
      # 之前 `legacyPackages.aarch64-linux.systemConfigs.devbox` 就是个求值即报错的
      # attr：不在 checks 里（checks.nix 只把 system-manager-devbox 挂在 x86_64-linux），
      # 所以 CI 一直没暴露，只有遍历所有 system 的 nix flake check / 脚本会撞上。
      # 收口方式和 modules/apps/kexec-image、cloud-vm-image 一致。
      legacyPackages = lib.optionalAttrs (system == "x86_64-linux") {
        systemConfigs.devbox = devboxConfig;
      };
    };
}
