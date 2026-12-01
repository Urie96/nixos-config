# rclone：配置走 Home Manager 的 programs.rclone（上游模块），不再自己包 wrapper。
#
# 凭据是 clan 共享 vars（和 modules/features/api-keys.nix 同一条链路）：
#
#   vars/shared/rclone-<服务>/<file>           （sops 加密，随仓库走）
#     --clan/helper-->  sops.secrets          （owner = 主用户，0400）
#     --programs.rclone.remotes.*.secrets-->   rclone config update 注入到
#                                              ~/.config/rclone/rclone.conf
#
# owner 直接写在 generator 的 files.<file>.owner 上：NixOS/darwin 由 clan 搬进
# sops.secrets，devbox 由 self.lib.clanVars.sopsSecretsFor 搬。所以 secret 本体
# （/run/secrets/vars/...）就是主用户可读的，HM 直接读它，不需要 sops.templates。
# droid 同理，只是 sops 在 HM 层、没有 owner 概念（文件就在 $HOME 下）。
#
# vars 里存的是明文：rclone 的 `config update` 会对 password 类型字段再做一次
# obscure，而旧 wrapper 的 secrets.yaml 里存的是已经 obscure 过的值，直接喂进去
# 会被二次 obscure（登录必然失败）。switch_ftp 的 dummy pass 不是真凭据，继续
# 留在 config 里。
#
# 和旧 wrapper 的差别：wrapper 把渲染结果放在 $XDG_RUNTIME_DIR（不落盘），
# programs.rclone 则按上游行为把凭据写进 ~/.config/rclone/rclone.conf（0600）。
# 轮换：`clan vars set <机器> rclone-<服务>/<file>`（或 regenerate 后重新部署）。
{ self, lib, ... }:
let
  # NixOS / nix-darwin / system-manager 共用的系统侧胶水：
  #   · 声明 generator（clan CLI 据此生成/授权 vars，owner 也在里面）
  #   · 顺手把 homeModules.rclone 挂到主用户上：系统侧 import rclone 就等于
  #     宣布“这台机器的 rclone 走 HM”，不需要场景文件再单独写一遍
  #
  # 不做存在性判断：devbox 的 helper 直接从 generator 声明算 sops.secrets，
  # var 没生成 / 机器不是 recipient 时，eval 阶段 hashFile 会直接失败。
  systemSide =
    { config, ... }:
    let
      # generator → 它产出的文件。generator 名同时决定 vars 目录和 sops secret 名
      # （vars/shared/<generator>/<file>）。clan 的 prompts 是按 generator 声明的，
      # 所以这里必须保留这层分组。
      credentials = {
        rclone-openlist = [ "pass" ];
        rclone-aws-s3-backup = [
          "access_key_id"
          "secret_access_key"
        ];
        rclone-google-drive = [
          "client_secret"
          "token"
        ];
        rclone-nextcloud = [ "pass" ];
      };
    in
    {
      clan.core.vars.generators = lib.mapAttrs' (
        gen: files:
        lib.nameValuePair gen {
          share = true;
          prompts = lib.genAttrs files (_: {
            type = "hidden";
            persist = true;
            description = "rclone：${gen} 的凭据（外部申请，所有机器共用一份）";
          });
          files = lib.genAttrs files (_: {
            owner = config.my.mainUser.name;
          });
        }
      ) credentials;
      hm.imports = [ self.homeModules.rclone ];
    };

in
{
  flake.nixosModules.rclone = systemSide;
  flake.darwinModules.rclone = systemSide;
  flake.sysModules.rclone = systemSide;

  # droid 没有「跑 unit」的东西：programs.rclone 的 config 只在 Linux 生成
  # systemd user unit `rclone-config.service`、在 Darwin 生成 launchd agent，
  # droid 两个都没有（droid-sops.nix 里还把 systemd.user.enable 整个关掉了），
  # unit 定义仍留在 config 里但永远没人执行 —— 表现就是 ~/.config/rclone/ 一直
  # 不出现（rclone 自己只会拿默认值）。
  #
  # 学 droid-sops 的做法：那个 unit 的 ExecStart 就是 HM 生成的 `rclone-config`
  # 脚本（install 一份去掉 secret 的 ini 到临时文件 → 逐个 `rclone config
  # update` 注入 → 原子 mv 到 rclone.conf），在 activation 里自己跑一遍即可。
  # 顺序排在 sops-install 之后：凭据要从 sops 解出来的文件里读。
  # 失败只警告：secret 没解出来时不该让整次激活失败（pull-deploy 会卡在旧
  # generation），而且脚本失败时不会动已有的 rclone.conf。
  flake.droidModules.rclone =
    { ... }:
    {
      imports = [ systemSide ];

      home-manager.sharedModules = [
        (
          { config, lib, ... }:
          let
            rcloneConfigScript = lib.head (
              lib.toList config.systemd.user.services.rclone-config.Service.ExecStart
            );
          in
          lib.mkIf (config.programs.rclone.enable && config.programs.rclone.remotes != { }) {
            # 吞掉成功时的输出：脚本里每个 remote 都是 `rclone config update
            # --non-interactive`，而 --non-interactive 的语义是「需要提问就把问题
            # 以 JSON 打出来」而不是「静默」。google_drive 的 token 是秘密、初始
            # ini 里没有，走 drive 认证状态机时还会多打两块（config_is_local /
            # config_change_team_drive）。在 NixOS/darwin 上这些进 user service
            # 的日志，droid 没有 unit，只能落在这条 activation 的终端里 —— 成功时
            # 没必要看，失败时（rclone 报错走 stderr）再整段打出来。
            home.activation.rclone-config = lib.hm.dag.entryAfter [ "sops-install" ] ''
              if ! _rclone_out="$($DRY_RUN_CMD ${rcloneConfigScript} 2>&1)"; then
                echo "$_rclone_out" >&2
                echo "rclone: 生成 rclone.conf 失败（secret 还没解出来？）" >&2
              fi
            '';
          }
        )
      ];
    };

  # Home Manager 入口：装进 home profile，配置由 programs.rclone 管。
  #
  # secret 一律读系统层（`osConfig.sops`）：NixOS / darwin / system-manager 是
  # sops-nix 自己的选项，droid 是 modules/features/droid-sops.nix 提供的薄壳。
  flake.homeModules.rclone =
    {
      osConfig,
      lib,
      ...
    }:
    {
      programs.rclone = {
        enable = true;
        remotes =
          let
            secPath = gen: file: osConfig.sops.secrets."vars/shared/${gen}/${file}".path;
          in
          {
            openlist = {
              config = {
                type = "webdav";
                url = "https://openlist.lubui.com:8443/dav/";
                user = "urie";
                vendor = "other";
              };
              secrets.pass = secPath "rclone-openlist" "pass";
            };

            aws_s3_backup = {
              config = {
                type = "s3";
                provider = "AWS";
                region = "ap-east-1";
                location_constraint = "ap-east-1";
                storage_class = "DEEP_ARCHIVE";
              };
              secrets = {
                access_key_id = secPath "rclone-aws-s3-backup" "access_key_id";
                secret_access_key = secPath "rclone-aws-s3-backup" "secret_access_key";
              };
            };

            cloud_backup = {
              config = {
                type = "alias";
                remote = "aws_s3_backup:urie-backup-bucket";
              };
              secrets = { };
            };

            google_drive = {
              config = {
                type = "drive";
                client_id = "951852859220-rbpv9q1llrh7aa53fmg4ek68jd462nbd.apps.googleusercontent.com";
                scope = "drive";
                team_drive = "";
              };
              secrets = {
                client_secret = secPath "rclone-google-drive" "client_secret";
                token = secPath "rclone-google-drive" "token";
              };
            };

            home_sftp = {
              config = {
                type = "sftp";
                host = "home.lubui.com";
                user = "urie";
                key_file = "~/.ssh/id_rsa";
                shell_type = "unix";
                md5sum_command = "md5sum";
                sha1sum_command = "sha1sum";
              };
              secrets = { };
            };

            # Switch 上的 sys-ftpd：匿名登录、密码为空。rclone 的 ftp backend 会无条件
            # 执行 obscure.Reveal(pass)，空 pass 直接报 "input too short when revealing
            # password"，所以放一个（已 obscure 的）占位密码。
            switch_ftp = {
              config = {
                type = "ftp";
                host = "192.168.2.119";
                port = "5000";
                user = "anonymous";
                pass = "_uLeSsnqBXR3JZVoELU9BcuKBcJ7"; # rclone obscure dummy
              };
              secrets = { };
            };

            nextcloud = {
              config = {
                type = "webdav";
                url = "https://cloud.lubui.com:8443/nextcloud/remote.php/dav/files/urie/";
                vendor = "nextcloud";
                user = "urie";
              };
              secrets.pass = secPath "rclone-nextcloud" "pass";
            };
          };

      };
    };
}
