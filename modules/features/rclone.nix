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
  flake.droidModules.rclone = systemSide;

  # Home Manager 入口：装进 home profile，配置由 programs.rclone 管。
  #
  # secret 的来源跟 sops 装在哪一层走：
  #   · NixOS / nix-darwin：sops-nix 在系统层 → osConfig.sops.secrets
  #   · nix-on-droid：只有 HM 模块（modules/features/droid-sops.nix）→
  #     HM 自己的 config.sops.secrets（顶层 config 里没有 sops）
  flake.homeModules.rclone =
    {
      config,
      osConfig,
      lib,
      ...
    }:
    {
      programs.rclone = {
        enable = true;
        remotes =
          let
            sopsSecrets = if osConfig ? sops then osConfig.sops.secrets else config.sops.secrets;
            secPath = gen: file: sopsSecrets."vars/shared/${gen}/${file}".path;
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
