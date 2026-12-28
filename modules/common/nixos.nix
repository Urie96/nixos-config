{ withSystem, ... }:
{
  # https://search.nixos.org/options?channel=unstable
  flake.nixosModules.common =
    {
      config,
      self,
      lib,
      pkgs,
      ...
    }:
    let
      partsArgs = withSystem config.nixpkgs.hostPlatform.system (args: args);
    in
    {
      imports = [
        self.inputs.srvos.nixosModules.common
        self.inputs.srvos.nixosModules.mixins-nix-experimental
        self.inputs.srvos.nixosModules.mixins-trusted-nix-caches
      ];

      _module.args = { inherit (partsArgs) self' inputs'; };

      boot.kernel = {
        sysctl = {
          "net.ipv4.conf.all.forwarding" = true;
        };
      };

      # HF_ENDPOINT 是给进程读的（huggingface_hub / transformers，常见于服务、
      # GUI 应用、`ssh host cmd`），不只为 shell 服务，所以放 sessionVariables：
      # 它经 pam_env 进 /etc/pam/environment（所有 PAM 会话，含 sshd 的非交互
      # 命令），同时被合并进 environment.variables 写 /etc/set-environment。
      # 反过来 `environment.variables` 只进 /etc/set-environment，没有 shell 就
      # 拿不到，不能用来放这种变量。
      #
      # EDITOR 则是纯 shell 变量（非 shell 进程读的编辑器都在各自 config 里，比如
      # git 的 core.editor），交互 shell 的唯一来源是 modules/features/fish/default.nix
      # 的 home.sessionVariables（nvim）。系统层这里不再设置：srvos 的 server profile 已经通过
      # `programs.vim.defaultEditor` 给了 `EDITOR=vim`（vim 因此在 systemPackages
      # 里），正好当 `sudo -e`、`crontab -e` 这类非交互场景的兜底。
      environment.sessionVariables = {
        HF_ENDPOINT = "https://hf-mirror.com";
      };

      documentation = {
        info.enable = false;
        nixos.enable = lib.mkForce false;
        doc.enable = false;
      };

      # mitmproxy 的 CA 信任在 modules/features/mitmproxy（只给装了它的机器）。

      time.timeZone = "Asia/Shanghai";

      # Use memory more efficiently at the cost of some compute
      zramSwap.enable = true;

      console.earlySetup = true;

      services.openssh.enable = true;

      # journald 默认不设上限，SystemMaxUse 会取文件系统的 10%（这台机器就是 ~90G）。
      # 实际约 50MB/天，这里给个兜底：总占用封顶 2G、单文件 200M，避免日志无限涨。
      services.journald.settings.Journal = {
        SystemMaxUse = "2G";
        SystemMaxFileSize = "200M";
      };

      programs = {
        nano.enable = false;
        nix-ld.enable = true;
        # direnv = {
        #   enable = true;
        #   nix-direnv.enable = true;
        # };
      };

      security.sudo.wheelNeedsPassword = false; # sudo without password
      programs.command-not-found.enable = false;

      i18n.defaultLocale = "zh_CN.UTF-8";
      # NixOS 默认会按 i18n.supportedLocales 对 glibcLocales 做 override，生成只有本机
      # 配置才有的派生（缓存里没有，每次 nixpkgs 更新都要本地重编）。直接用 nixpkgs
      # 默认的 allLocales = true 版本，可命中 cache.nixos.org，代价是 locale 表大一些。
      i18n.glibcLocales = pkgs.glibcLocales;

      environment.systemPackages = with pkgs; [
        kitty.terminfo
        lm_sensors
      ];
    };

}
