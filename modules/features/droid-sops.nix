# nix-on-droid 上的 sops-nix。
#
# 只有 Home Manager 那个模块能用：NixOS 模块靠 systemd oneshot + 把 /run/secrets
# 挂成 ramfs + chown root:keys，droid 三样都没有（chroot 是假 root、没有 systemd、
# /run 也不存在）。HM 模块是 userMode（`-ignore-passwd`、不 mount、不 chown），
# 正好对付 Android：uid 10353 在 /etc/passwd 里都查不到（见
# modules/machines/nix-on-droid.nix 里关于 uid 的注释）。
#
# 为了和 NixOS / darwin / system-manager 写法一致，这里在 **droid 层**摆一个
# `config.sops.*` 的外观（secrets / templates / placeholder），消费方按系统级
# 的写法声明，看不到 HM：
#
#   options.sops.secrets     clan generator 声明派生出来的 secret（带前面算好的 path）
#   options.sops.templates   渲染文件（content 等原样透传，只有 path 有默认值）
#   options.sops.placeholder sops-nix 的占位符公式（只读）
#
# 值全部透传给 HM 的 sops-nix 模块，**由它的 submodule 做校验**（所以这里不复制
# sops 的 schema，只声明一个 `path`）。真正的工作 —— manifest、age-keygen、
# `sops-install-secrets` —— 仍然由 HM 模块完成：
#   · HM 模块的触发器只有 systemd user unit 和 launchd，droid 都没有，所以关掉
#     HM 的 systemd 模块和那段 systemctl 调用；
#   · 自己跑它生成的那个脚本 —— `systemd.user.services.sops-nix.Service.ExecStart`
#     就是 sops-nix 的 `writeShellScript "sops-nix-user"`，里面已经包含
#     age-keygen（generateKey）+ `sops-install-secrets -ignore-passwd <manifest>`。
#     不复制上游的 manifest 逻辑，升级 sops-nix 也不会飘。
#
# 落点全在 $HOME 下：droid 上可写的只有 app 的 files/ 目录和 $HOME，而 userMode
# 本来就该写 per-user 目录。
#
# ── age 密钥（唯一必须手工的一步）────────────────────────────────────────────
#
# 服务器上的 key 是 clan deploy 时传到 /var/lib/sops-nix/key.txt 的；droid 没有
# deploy 通道，所以由设备自己生成（generateKey = true）：
#
#   1. 首次激活（`pull-deploy` / `nix-on-droid switch`）会生成
#      $HOME/.local/state/sops/key.txt —— 此时解不开任何 secret（还没被授权），
#      下面的步骤只打 warning，不会让激活失败；
#   2. 设备上 `grep public ~/.local/state/sops/key.txt`；
#   3. 管理机上 `clan secrets machines add nix-on-droid <age1...>`，
#      再 `clan vars fix nix-on-droid` 给每个 shared secret 补上 recipient；
#   4. 下一轮部署就能解出 api-keys 那些 var。
#
# 重装 app / 清数据会连 $HOME 一起删掉，也就是丢 key，需要重做 2-4。
{ self, ... }:
{
  flake.droidModules.sops =
    {
      config,
      lib,
      ...
    }:
    let
      home = config.user.home;
      stateDir = "${home}/.local/state/sops";
      secretsDir = "${stateDir}/secrets";
      renderedDir = "${secretsDir}/rendered";
      keyFile = "${stateDir}/key.txt";
    in
    {
      options.sops = {
        # 不透传 schema：sopsFile/format/mode/owner… 都当 attrs 收下，转发给 HM 的
        # sops-nix submodule 校验。只补一个我们自己要读的 `path`。
        secrets = lib.mkOption {
          type = lib.types.attrsOf (
            lib.types.submodule (
              { name, ... }:
              {
                freeformType = lib.types.attrs;
                options.path = lib.mkOption {
                  type = lib.types.str;
                  default = "${secretsDir}/${name}";
                };
              }
            )
          );
          default = { };
          description = "droid 上能解的 clan var（由 generator 声明派生）+ path。";
        };

        # 消费方只写 content/mode（或 file），path 由这里给默认值；其余原样交给 HM。
        templates = lib.mkOption {
          type = lib.types.attrsOf (
            lib.types.submodule (
              { name, ... }:
              {
                freeformType = lib.types.attrs;
                options.path = lib.mkOption {
                  type = lib.types.str;
                  default = "${renderedDir}/${name}";
                };
              }
            )
          );
          default = { };
          description = "droid 上渲染的 sops 模板；内容由 HM 的 sops-nix 渲染。";
        };

        # sops-nix 的占位符公式（modules/home-manager/templates.nix）：
        #   "<SOPS:${sha256 name}:PLACEHOLDER>"
        # 只读——消费方不该自己编。
        placeholder = lib.mkOption {
          readOnly = true;
          type = lib.types.attrsOf lib.types.str;
          default = lib.mapAttrs (
            name: _: "<SOPS:${builtins.hashString "sha256" name}:PLACEHOLDER>"
          ) config.sops.secrets;
          description = "secret 名 → sops 占位符（由名字算，和 sops-nix 一致）。";
        };
      };

      # droid 上声明过的 clan var 全在这里声明一次（和 devbox 的
      # modules/machines/devbox.nix 里的 helper 同一个思路：NixOS / darwin 由 clan
      # 自己按 generator 声明，droid 没有那层，所以这里补齐）。以后给 droid 单独加
      # generator 时不用再碰消费方的模块。
      config.sops.secrets = self.lib.clanVars.sopsSecretsFor "nix-on-droid" config.clan.core.vars.generators;

      config.home-manager.sharedModules = [
        self.inputs.sops-nix.homeManagerModules.sops
        (
          {
            config,
            lib,
            osConfig,
            pkgs,
            ...
          }:
          let
            # HM 的 systemd 模块把 service 配置值统一归成 list（这里只有一个元素）：
            # 这个 store path 就是 sops-nix 的 `writeShellScript "sops-nix-user"`。
            sopsScript = lib.head (lib.toList config.systemd.user.services.sops-nix.Service.ExecStart);

            stripOwner = lib.mapAttrs (
              _: v:
              removeAttrs v [
                "owner"
                "group"
              ]
            );
          in
          {
            # 每个 secret 都自带 sopsFile，但 HM 模块的这个选项没有默认值
            # （clan 在 NixOS 侧也是塞一个空的 dummy 文件糊过去的）。
            sops.defaultSopsFile = pkgs.emptyFile;

            sops.age = {
              inherit keyFile;
              generateKey = true;
            };

            # 默认是 %r/secrets.d，依赖 $XDG_RUNTIME_DIR（Android 上不存在）。
            sops.defaultSecretsMountPoint = "${stateDir}/secrets.d";
            sops.defaultSymlinkPath = secretsDir;

            # 原样转发 droid 层的声明，让 sops-nix 的 submodule 校验。
            # 唯一的加工：HM 的 secrets/templates 都没有 owner/group（文件就在
            # $HOME 下、归 app 用户），消费方按系统级写法给的这两个键在这里丢掉。
            sops.secrets = stripOwner osConfig.sops.secrets;
            sops.templates = stripOwner osConfig.sops.templates;

            # HM 这边 systemd.user.services.<name> 已经没有单服务的 `enable` 选项了
            # （整个 unit 变成自由格式的 systemd 段，再写 `enable` 会报
            # "not of type attribute set of ..."），只能整块关掉 systemd 模块。
            # droid 上本来就没有 systemd：这样既不生成 $XDG_CONFIG_HOME/systemd/user
            # 下的死 unit，也不跑 reloadSystemd 那条 `systemctl --user` activation。
            # sops-nix 的 unit 定义（Service.ExecStart）仍留在 config 里，上面的
            # sopsScript 照样能取到。
            systemd.user.enable = lib.mkForce false;
            home.activation.sops-nix = lib.mkForce "";

            home.activation."sops-install" = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
              # userMode 下 sops-install-secrets 无条件读 $XDG_RUNTIME_DIR（哪怕
              # manifest 里没有任何 %r 路径），没有就报
              # "cannot figure out runtime directory"。Android 上没人设它。
              XDG_RUNTIME_DIR="''${XDG_RUNTIME_DIR:-${home}/.cache/run}"
              mkdir -p "$XDG_RUNTIME_DIR"
              export XDG_RUNTIME_DIR

              # 解不开只警告：设备刚重装 / 公钥还没被 clan 授权时这是必然状态，
              # 而 activation 非零退出会让 pull-deploy 每 6 小时失败一次、设备永远
              # 停在旧 generation（modules/features/pull-deploy.nix 激活后会校验
              # $current 指向）。
              $DRY_RUN_CMD ${sopsScript} \
                || echo "sops: 解密失败（设备的 age 公钥还没被 clan 授权？）" >&2
            '';
          }
        )
      ];
    };
}
