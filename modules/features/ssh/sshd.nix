{
  lib,
  ...
}:
{
  # 所有环境的 sshd 都接受 BATON_SOCKET（客户端带上它，baton 才能在远程会话里
  # 复用本机的 socket）。各环境的开关名和落点不一样：
  #   - NixOS：settings.AcceptEnv 渲染成 `AcceptEnv BATON_SOCKET`
  #   - nix-darwin：extraConfig 写进 /etc/ssh/sshd_config.d/100-nix-darwin.conf
  #   - nix-on-droid：self.droidModules.common 里的 droid-openssh 模块把
  #     extraConfig 追加到 /etc/ssh/sshd_config 末尾
  #   - system-manager：用内置的移植版 openssh 模块的 settings.AcceptEnv
  # 导入方式：modules/scene/base.nix（所有机器）和 modules/common/base-image.nix
  # （装机镜像）都 import 了对应的 `sshd`。
  flake.nixosModules.sshd = {
    services.openssh.settings.AcceptEnv = [ "BATON_SOCKET" ];
  };

  flake.darwinModules.sshd = {
    services.openssh.extraConfig = "AcceptEnv BATON_SOCKET";
  };

  flake.droidModules.sshd = {
    services.openssh.extraConfig = "AcceptEnv BATON_SOCKET";
  };

  # system-manager（devbox 这类 Debian 宿主）：system-manager 自己已经把 nixpkgs 的
  # nixos/modules/services/networking/ssh/sshd.nix 移植了一份内置模块
  # （<system-manager>/nix/modules/upstream/nixpkgs/openssh.nix，默认就 import 了，
  # `settings.AcceptEnv` 包含在内），所以这里不能再去 import nixpkgs 的 sshd.nix，
  # 否则两边重复声明 services.openssh.*，求值会报 "already declared"。
  #
  # enable = true 表示「由 system-manager 接管」：它会写 /etc/ssh/sshd_config、
  # mask 发行版的 ssh.service/ssh.socket，改用 /usr/sbin/sshd 起
  # ssh-system-manager.service（ExecStartPre 先跑 `sshd -t`）。
  # 不 enable 的话 settings/extraConfig 不会落到任何地方。
  #
  # 为什么要接管：只有接管了 sshd_config，`AuthorizedKeysFile` 才是声明式的——
  # 那个移植模块默认就把 `/etc/ssh/authorized_keys.d/%u` 写进去，并把
  # `users.users.<n>.openssh.authorizedKeys` 落成那个文件，于是「work-macbook
  # 上报 IP」那把 root 公钥可以完全写在 nix 里（见 modules/scene/work.nix），
  # 不用再手工往 ~/.ssh/authorized_keys 或宿主的 sshd_config 里加东西。
  #
  # 下面的 settings / extraConfig 是把发行版原来那份 sshd_config 里**生效**的项
  # 照拄过来的（剩下的大多是 OpenSSH 早就删掉的废弃项），目的只是减少切换前后的
  # 行为差异；旧文件会被 system-manager 备份成
  # /etc/ssh/sshd_config.system-manager-backup，出问题可以对照/回滚。
  flake.sysModules.sshd = {
    services.openssh = {
      enable = true;

      # system-manager 完全不碰宿主的防火墙（它内置的 networking.firewall 只是个
      # 空壳 mock，配了也只会打一条 "Firewall port configurations are set but
      # will not be applied" 的 evaluation warning）。而移植版 openssh 模块的
      # openFirewall 默认是 true，会往 networking.firewall.allowedTCPPorts 塞 22，
      # 于是每次 switch 都刷那条警告。devbox 的 22 端口由宿主/上游网络策略负责，
      # 这里明确关掉。
      openFirewall = false;

      settings = {
        # 原文件：AcceptEnv LANG LC_*（BATON_SOCKET 是仓库自己的约定）。
        AcceptEnv = [
          "BATON_SOCKET"
          "LANG"
          "LC_*"
        ];
        # 原文件：PasswordAuthentication no + ChallengeResponseAuthentication no。
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
        # 原文件是 `PermitRootLogin yes`；只开 key 登录就够了（给 work-macbook
        # 的 IP 上报用），密码登录一律禁止。
        PermitRootLogin = "prohibit-password";
        # 原文件：UsePAM yes、UseDNS no、MaxAuthTries 4、ClientAlive* 。
        UsePAM = true;
        UseDns = false;
        MaxAuthTries = 4;
        ClientAliveInterval = 28800;
        ClientAliveCountMax = 3;
        PrintMotd = false;
        # 原文件是 X11Forwarding yes；这台是纯终端开发机，明确关掉。
        X11Forwarding = false;
      };

      # 原文件末尾那段：给公司跳板/控制台的固定 IP 开 password 认证。
      # 它在全局 PasswordAuthentication no 之后，靠 Match 重新开；必须放在文件
      # 最后，否则后面的配置会被带进 Match 块。
      extraConfig = ''
        Match Address 10.8.8.34,10.8.8.35,fdbd:dc00::10:8:8:34,fdbd:dc00::10:8:8:35,122.14.230.70,123.103.49.240
          PasswordAuthentication yes
        Match all
      '';
    };

    # 移植版 openssh 模块给 ssh-system-manager.service 声明了
    # aliases = [ "ssh.service" "sshd.service" ]，但 system-manager 不支持 unit
    # alias：option 收下、什么也不生成，只在每次求值时通过 lib.warnIf 打一条
    # "...does not support systemd unit aliases ... Affected units:
    # ssh-system-manager.service"（见 system-manager 的 nix/modules/systemd.nix
    # 和 upstream issue #423）。
    #
    # 让发行版那两套 unit 失效的是 systemd.maskedUnits（ssh.service/ssh.socket，
    # 由同一个 openssh 模块声明），和 aliases 没有关系，所以清空它对行为没有影响，
    # 纯粹是为了消掉那条 eval 警告。
    systemd.services.ssh-system-manager.aliases = lib.mkForce [ ];
  };
}
