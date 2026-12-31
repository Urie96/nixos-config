# 无头机器上的 rbw-agent systemd user socket/service + 开机解锁（方案 B）。
#
# 不用 `rbw ssh-agent install`：那会往 ~/.config/systemd/user 写非声明式文件，还
# 顺带接管 SSH_AUTH_SOCK；这里只要 rbw 的 control socket，unit 由 Home Manager 生成。
# 机器侧只需 import 本模块（并已 import rbw 的 programs 配置，见 rbw.nix）。
#
# 服务/socket 的名字和路径必须和 rbw 的约定一致：`rbw-agent.service` 存在时，rbw
# 客户端会走 `systemctl --user start rbw-agent.service`，默认 profile 的 control
# socket 在 `$XDG_RUNTIME_DIR/rbw/socket`。agent 自己开机启动（WantedBy=default.target），
# 每次启动/重启后由 ExecStartPost 里的 rbw-unlock 脚本自动解锁。
#
# 主密码走 clan shared vars（sops 加密随仓库走），owner 设为主用户，sops-nix 解出的
# 文件是主用户可读的 0400。首次/轮换：
#   printf '%s' '<Vaultwarden 主密码>' | clan vars set <machine> rbw-master-password/key
#   clan vars fix <machine>
{ ... }:
let
  # NixOS / system-manager 的 HM 配置都能读到系统层的 sops.secrets（NixOS 由
  # clan-core 从 generator 映射，devbox 由 sopsSecretsFor 派生），路径同为
  # /run/secrets/vars/shared/rbw-master-password/key。
  common =
    { config, lib, pkgs, ... }:
    let
      # 密码不进 unit 文件和环境变量，直接从 sops 解出的文件喂 stdin；
      # --password-stdin 不经过 pinentry，适合无头 user service。
      unlockScript = pkgs.writeShellScript "rbw-unlock" ''
        set -euo pipefail
        exec ${pkgs.rbw}/bin/rbw unlock --password-stdin < ${config.sops.secrets."vars/shared/rbw-master-password/key".path}
      '';
    in
    {
      clan.core.vars.generators.rbw-master-password = {
        share = true;
        prompts.key = {
          type = "hidden";
          persist = true;
          description = "rbw 主密码（Vaultwarden master password），用于无头机器开机解锁本地 vault";
        };
        files.key.owner = config.my.mainUser.name;
      };

      hm.systemd.user.sockets.rbw-agent = {
        Unit.Description = "rbw-agent control socket";
        Socket = {
          ListenStream = "%t/rbw/socket";
          SocketMode = "0600";
          DirectoryMode = "0700";
          RemoveOnStop = false;
          FileDescriptorName = "control";
          Service = "rbw-agent.service";
        };
        Install.WantedBy = [ "sockets.target" ];
      };

      hm.systemd.user.services.rbw-agent = {
        Unit = {
          Description = "rbw-agent (Bitwarden vault agent)";
          Wants = [ "rbw-agent.socket" ];
          After = [ "rbw-agent.socket" ];
        };
        Service = {
          ExecStart = "${pkgs.rbw}/bin/rbw-agent --service";
          # 每次 agent 启动/重启都立刻解锁：开机由 default.target 拉起 service，
          # agent 崩溃被 systemd/Socket 重新拉起时也会走这里自动再解锁。
          # 解不开就让 service 失败，交给 Restart 有限重试。
          ExecStartPost = unlockScript;
          Restart = "on-failure";
          RestartSec = 2;
          # rbw 的 pinentry 配置是绝对路径，这里仍带上 pinentry-tty 以匹配默认配置
          # （正常 unlock 走 --password-stdin，不会触发 pinentry）。
          Environment = [
            "PATH=${lib.makeBinPath [ pkgs.rbw pkgs.pinentry-tty ]}"
          ];
        };
        Install.WantedBy = [ "default.target" ];
      };
    };
in
{
  flake.nixosModules.rbw-headless = common;
  # devbox 的假机器由 devbox.nix 里的 sopsSecretsFor 声明 sops.secrets，unit 与
  # NixOS 共用同一份 Home Manager 配置。
  flake.sysModules.rbw-headless = common;
}
