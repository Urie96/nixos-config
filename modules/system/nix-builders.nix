{ self, ... }:
# 远程 builder 派发，按「哪一组 client 用」分成两套（名字后缀就是组名）：
#
#   home：home-server 派给 orangepi5plus（aarch64-linux）和 mac-mini
#         （aarch64-darwin），x86_64-linux 由 home-server 自己编。
#   work：devbox 派给 work-macbook（aarch64-darwin），x86_64-linux 自己编。
#
# 两组各用**独立的一把 key**（`nix-builder-ssh` / `nix-builder-ssh-work`），
# 不跨组共享：work 那台是公司机器，这把 key 泄露、被换掉、或者哪天要重生成，
# 都不该牵连家里的 builder；反过来家里的 key 也进不了公司这台机的
# authorized_keys。
#
# 为什么不用 clan 的 `deploy.buildHost`：那是「把这次 nixos-rebuild 挪到另一台机器上
# 执行」，每台机器只能指定一个，且要求架构与目标一致；这里要的是 nix daemon 级别的
# 跨架构派发（`nix.buildMachines`）。clan-core 目前没有对应模块，所以这里自己写，
# 但只用到 nixpkgs 的标准选项 + clan vars，跟 modules/services/cache-push.nix 的 ssh-ng
# 用法正好互为镜像（那边是推 store，这边是拉 builder）。
let
  homeKey = "nix-builder-ssh";
  workKey = "nix-builder-ssh-work";

  # builder 侧的 ssh 用户：直接用 root。
  #
  # 不自己建账号的理由：builder 侧这个账号无论如何都得在 nix.settings.trusted-users
  # 里（ssh-ng 要把输入闭包写进对方 store），所以换账号并不会降权；真正的闸门是
  # 下面 authorized_keys 里的 restrict + forced command，跟账号是谁无关。而在 macOS
  # 上建账号还要走 sysadminctl + 唯一的 uid/gid 分配（撞号就 eDSRecordAlreadyExists，
  # 还会留下空记录把激活卡死），运维成本远高于收益。root 本来就在 trusted-users 里，
  # clan 部署本来也是以 root 登录，所以只需要往 root 的 authorized_keys 里加一行。
  #
  # 代价说明：万一哪天这行 authorized_keys 的 `restrict,command=...` 被写坏或删掉，
  # 这把 key 就从「只能说 store 协议」变成「root 可登录」，比专用账号的同类失误严重。
  # 另外 builder 日志里远程构建会显示成 root，和 clan 部署混在一起。
  builderUser = "root";

  # 一个生成器 = 一把 key。参数化是因为 home / work 各要一把（见文件头）。
  #
  # share = true：同一组的机器共用同一把 —— builder 侧把它写进 root 的
  # authorized_keys，client 侧的 nix daemon（以 root 跑）用它登录。
  #
  # 为什么必须是 root 有 key：`nix.buildMachines` 的 ssh 是由本机 nix daemon 发起的，
  # 不是主用户的 shell，所以 `~/.ssh/id_ed25519` 用不上（root 也读不了别人的私钥，
  # ssh 会按 st_uid 拒绝）。
  #
  # 代价：import 本模块（对应组）的机器都会拿到这把私钥 —— 包括 builder 自己。
  # 这是 `files.<name>.key` 的 deploy 默认为 true 的结果，也是「新增一台机器要
  # `clan vars fix <机器>` 把它的公钥加进 recipient」的原因：漏了这一步，
  # sops-install-secrets 会在激活时直接失败（`0 successful groups required, got 0`）。
  # 防御靠 authorized_keys 里的 restrict + command —— 用这把 key 登录后只能跑
  # nix daemon 的 ssh-ng 协议，没有 shell，也不能转发端口/agent。
  mkAccessKey =
    keyName:
    { pkgs, ... }:
    {
      clan.core.vars.generators.${keyName} = {
        share = true;
        files."${keyName}.key" = { };
        files."${keyName}.pub".secret = false;
        runtimeInputs = [ pkgs.openssh ];
        script = ''
          ssh-keygen -q -t ed25519 -N "" -C ${keyName} -f "$out/${keyName}.key"
          mv "$out/${keyName}.key.pub" "$out/${keyName}.pub"
        '';
      };
    };

  # 公钥在求值期从 vars/ 里读（.value），和 cache-push 取自己的公钥是同一个套路，
  # 所以新生成器第一次用之前要先 `clan vars generate`。
  restrictedKey =
    keyName: lib: config:
    let
      pubKey = lib.trim config.clan.core.vars.generators.${keyName}.files."${keyName}.pub".value;
    in
    ''restrict,command="${config.nix.package}/bin/nix-daemon --stdio" ${pubKey}'';

  # builder 侧：nixos / darwin 两份内容不同（darwin 还要补 root 的 uid/gid），
  # 各自再按组（home / work）取不同的 key。
  nixosBuilder =
    keyName:
    { config, lib, ... }:
    {
      imports = [ (mkAccessKey keyName) ];

      # clan 的 sshd 服务已经在维护 root 的 authorized_keys（inventory 里的
      # roles.server.settings.authorizedKeys），这里是列表合并，不会覆盖它们。
      users.users.root.openssh.authorizedKeys.keys = [ (restrictedKey keyName lib config) ];
    };

  darwinBuilder =
    keyName:
    { config, lib, ... }:
    {
      imports = [ (mkAccessKey keyName) ];

      # 不碰 sysadminctl / uid-gid 分配，只往 root 的 authorized_keys 里加一行：
      # nix-darwin 会写到 /etc/ssh/nix_authorized_keys.d/root，由 sshd_config.d 里的
      # AuthorizedKeysCommand 生效，不动 /var/root/.ssh/authorized_keys。
      #
      # 不要把它登记进 users.knownUsers：那样 nix-darwin 会当成本机管理账号去改它。
      # uid/gid 只有在这条定义被其它模块 merge 时才是必填项，这里给 root 的 0/0。
      users.users.root = {
        uid = 0;
        gid = 0;
        openssh.authorizedKeys.keys = [ (restrictedKey keyName lib config) ];
      };
    };

in
{
  # ── builder 侧（home 组：orangepi5plus / mac-mini）────────────────────
  flake.nixosModules.nix-builders-builder-home = nixosBuilder homeKey;
  flake.darwinModules.nix-builders-builder-home = darwinBuilder homeKey;

  # ── builder 侧（work 组：work-macbook）──────────────────────────────
  flake.darwinModules.nix-builders-builder-work = darwinBuilder workKey;

  # ── client 侧（home 组：home-server）───────────────────────────────
  flake.nixosModules.nix-builders-client-home =
    { config, ... }:
    let
      sshKey = config.clan.core.vars.generators.${homeKey}.files."${homeKey}.key".path;
    in
    {
      imports = [ (mkAccessKey homeKey) ];

      nix.distributedBuilds = true;

      # protocol 必须是 ssh-ng：authorized_keys 里的 forced command 写死了
      # `nix-daemon --stdio`，旧的 `ssh` 协议会跑 `nix-store --serve` 而对不上。
      nix.buildMachines = [
        {
          # RK3588，8 核 / 7G。原生 aarch64-linux，替代之前注释掉的 qemu binfmt。
          hostName = "orangepi5plus.lan";
          sshUser = builderUser;
          inherit sshKey;
          protocol = "ssh-ng";
          systems = [ "aarch64-linux" ];
          maxJobs = 6;
          speedFactor = 2;
          # 有 /dev/kvm，所以 kvm / nixos-test 也能真派过去。
          supportedFeatures = [
            "big-parallel"
            "benchmark"
            "kvm"
            "nixos-test"
            "uid-range"
          ];
        }
        {
          # M 系列，8 核 / 8G。只能原生编 aarch64-darwin；aarch64-linux 要靠
          # nix.linux-builder 的 VM，而且那个 VM 只监听 127.0.0.1:31022，跨机器用不了。
          hostName = "macmini.lan";
          sshUser = builderUser;
          inherit sshKey;
          protocol = "ssh-ng";
          systems = [ "aarch64-darwin" ];
          maxJobs = 4;
          speedFactor = 3;
          supportedFeatures = [
            "big-parallel"
            "benchmark"
          ];
        }
      ];

      # 主机公钥校验：orangepi5plus 走了 clan 的 sshd 服务，证书由共享 CA 签发给
      # `<machine>.lan`，home-server 的 /etc/ssh/ssh_known_hosts 里已有
      # `@cert-authority *.lan`，不用额外声明。mac-mini 是 darwin、不参与该服务，
      # 没有证书，这里钉死它的 ed25519 host key（重装系统后要更新这行）。
      programs.ssh.knownHosts.macmini = {
        hostNames = [
          "macmini.lan"
          "192.168.2.2"
        ];
        publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGqNUf+y2y3uD+HbjS8PZQW9HsIgbgea2uIqyy+3GJrb";
      };
    };

  # ── client 侧（work 组：devbox / system-manager）──────────────────
  # devbox 是公司内网的 x86_64-linux，自己编 x86_64-linux；只有跨到
  # aarch64-darwin（比如 nixbot 要构建 work-macbook 的 darwin 配置）时需要远端：
  # work-macbook 是原生 aarch64-darwin，网络也在公司内网，正好接这一格。
  #
  # key 是 work 组自己那把 `nix-builder-ssh-work`（和家里的 `nix-builder-ssh`
  # 无关）：私钥由 clan vars 生成、sops 投到 devbox，属主 root（nix daemon 以
  # root 跑，ssh 由 daemon 发起）。builder 侧 work-macbook import 了
  # flake.darwinModules.nix-builders-builder-work，root 的 authorized_keys 里
  # 有同一把 key 的公钥（restrict + 强制 `nix-daemon --stdio`）。
  #
  # 新生成器第一次用之前：
  #   clan vars generate devbox -g nix-builder-ssh-work
  # 之后新加消费机器（改 recipient）：
  #   clan vars fix <机器> -g nix-builder-ssh-work
  # 漏了 recipient 会在激活时炸：sops-install-secrets 报
  # `0 successful groups required, got 0`，整次激活失败（pull-deploy 会一直失败
  # 到修好为止），所以 vars 变更要和代码一起提交。
  flake.sysModules.nix-builders-client-work =
    { config, lib, ... }:
    let
      # system-manager 侧没有 clan 的 vars→sops 接线，secret 路径就是
      # modules/machines/devbox.nix 里 clanVars.sopsSecretsFor 声明出来的那个名字。
      sshKey = config.sops.secrets."vars/shared/${workKey}/${workKey}.key".path;
    in
    {
      imports = [ (mkAccessKey workKey) ];

      nix.distributedBuilds = true;

      # 和 home-server 一样 fail 而不是悄悄本地编：本地是 x86_64-linux，跨架构
      # 本来也编不了 aarch64-darwin，让报错直白一点。
      nix.settings.fallback = lib.mkForce false;

      nix.buildMachines = [
        {
          # 地址刻意不写死：work-macbook 是笔记本，IP 会变，由 /etc/hosts 里的
          # `work-macbook` 解析（本文件不改 /etc/hosts）。
          #
          # 端口 2222 是全仓库约定（公司网络不放 22 的入站）：这台机的
          # launchd.daemons.sshd-work 监听 2222，你自己的 `~/.ssh/config` 也是
          # 2222，三处各写一个 2222，不共享常量。
          #
          # 端口必须写在这里（`ssh-ng://root@host:port`）：真正发起连接的是
          # nix daemon（root），它不读主用户的 ~/.ssh/config，那行 `Host
          # work-macbook` 只对人手敲 ssh 有用。
          hostName = "work-macbook:2222";
          sshUser = builderUser;
          inherit sshKey;
          # 和 builder 侧 authorized_keys 的 forced command（nix-daemon --stdio）
          # 对齐，旧 `ssh` 协议会跑 nix-store --serve 而对不上。
          protocol = "ssh-ng";
          systems = [ "aarch64-darwin" ];
          maxJobs = 4;
          speedFactor = 3;
          supportedFeatures = [
            "big-parallel"
            "benchmark"
          ];
          # 主机公钥：null = 不在这里钉，让 ssh 去查 known_hosts。
          #
          # 必须能查到：nix 的 ssh-ng 走外部 ssh 客户端，没拿到 host key 就直接报
          # `Host key verification failed.`（没有 accept-new 那层容错），而且
          # daemon 以 root 跑，查的是 root 的 ~/.ssh/known_hosts 和
          # /etc/ssh/ssh_known_hosts。二选一：
          #
          # 1) 钉在这里（推荐，声明式、不碰 /etc）：在 Mac 或 devbox 上取
          #      ssh-keyscan -p 2222 -t ed25519 work-macbook | cut -d' ' -f2- | tr -d '\n' | base64 -w0
          #    把输出（host key 是这台机自己的 ed25519 key，与端口无关）填到
          #    下面。
          # 2) 写进 devbox 的 /etc/ssh/ssh_known_hosts（非 22 端口要用
          #    `[work-macbook]:2222` 这种写法）：
          #      ssh-keyscan -p 2222 -t ed25519 work-macbook \
          #        | sudo tee -a /etc/ssh/ssh_known_hosts
          #    （system-manager 没声明的 /etc 文件不会被覆盖，换 IP 也不用重新部署）
          publicHostKey = null;
        }
      ];
    };
}
