{ self, ... }:
{
  flake.sysModules.niks3-work =
    { config, ... }:
    {
      imports = [ self.sysModules.niks3 ];

      # 生成端：和 NixOS 上的 clan 写法完全一样，就写在消费它的模块里。
      # devbox 的假机器（modules/machines/devbox/default.nix 里的
      # flake.clanVarsOnlyMachines.devbox）会把这段声明搬进 clan。
      # share = false（默认）→ vars/per-machine/devbox/niks3/<file>
      #
      # 三个值都来自外部（TOS 控制台创建 AK/SK；api-token 是 niks3 服务端要求的
      # Bearer token），所以用 prompt + persist：第一次 `clan vars generate devbox`
      # 交互输入，之后从 vars/ 里读。灌值：
      #   printf '%s' '<值>' | clan vars set devbox niks3/<prompt>
      clan.core.vars.generators.niks3.prompts = {
        access-key = {
          type = "hidden";
          persist = true;
          description = "TOS access key（tos-s3-cn-north.byted.org 的 AK）";
        };
        secret-key = {
          type = "hidden";
          persist = true;
          description = "TOS secret key（同上，SK）";
        };
        api-token = {
          type = "hidden";
          persist = true;
          description = "niks3 push token（客户端 push 时用的 Bearer token）";
        };
      };

      # 消费端：sops.secrets 本身由 modules/machines/devbox/default.nix 的 helper
      # 统一声明，这里只补属主（默认 root:root 0400，服务以 niks3 用户跑，读不到）。
      sops.secrets = {
        "vars/per-machine/devbox/niks3/access-key".owner = "niks3";
        "vars/per-machine/devbox/niks3/secret-key".owner = "niks3";
        "vars/per-machine/devbox/niks3/api-token".owner = "niks3";
        # 签名私钥的 generator 在 modules/services/harmonia.nix（harmonia 也用它）。
        "vars/per-machine/devbox/nix-sign/secret".owner = "niks3";
      };

      services.niks3 = {
        enable = true;
        httpAddr = "0.0.0.0:5751";
        s3 = {
          endpoint = "tos-s3-cn-north.byted.org";
          bucket = "niks3";
          region = "china-north";
          accessKeyFile = config.sops.secrets."vars/per-machine/devbox/niks3/access-key".path;
          secretKeyFile = config.sops.secrets."vars/per-machine/devbox/niks3/secret-key".path;
        };
        apiTokenFile = config.sops.secrets."vars/per-machine/devbox/niks3/api-token".path;
        signKeyFiles = [ config.sops.secrets."vars/per-machine/devbox/nix-sign/secret".path ];
      };
    };
}
