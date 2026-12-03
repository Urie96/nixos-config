{ lib, self, ... }:
let

  work-common =
    {
      environment.variables = {
        WORK = "1";
      };

      # 个人身份是 modules/features/git.nix 里的 mkDefault，这里直接覆盖成公司身份
      # （原来是 wrappers.git.settings.user）。`hm` 是 home-manager 当前主用户配置的别名。
      hm = {
        programs.git.settings.user = {
          name = "yangrui.0";
          email = "yangrui.0@bytedance.com";
        };

        # pi 已经改成装进 home profile（见 modules/wrappers/pi/default.nix），
        # 所以覆盖点在 hm.wrappers.pi，不再是 system 层的 wrappers.pi。
        wrappers.pi = {
          settings = {
            # scene 是「按机器用途覆盖 wrapper 默认值」的地方，wrapper 里那套
            # deepseek/deepseek-flash 是通用默认，这里用 mkForce 让 work 场景赢。
            defaultModel = lib.mkForce "ep-20261120164206-s7lsp";
            defaultProvider = lib.mkForce "ark";
            enabledModels = [ "ark/*" ];
          };
          models.providers.ark = {
            api = "openai-responses";
            apiKey = "$ARK_API_KEY";
            baseUrl = "https://ark-cn-beijing.bytedance.net/api/v3";
            models = [
              {
                id = "ep-20261120164206-s7lsp";
                name = "deepseek-flash";
                contextWindow = 1000000;
                input = [
                  "text"
                  "image"
                ];
                reasoning = true;
              }
              {
                contextWindow = 1000000;
                name = "gpt-6.2-sol";
                id = "ep-20261120145837-mv2p5";
                input = [
                  "text"
                  "image"
                ];
                reasoning = true;
              }
            ];
          };
        };
      };
    };

in
{
  # codex 只有 Home Manager 实现：系统侧 import 它就会挂到主用户的 HM 上
  # （见 modules/features/codex.nix），work-common 里只留配置差异。
  flake.darwinModules.work = {
    imports = [
      self.darwinModules.codex
      work-common
    ];
  };

  flake.sysModules.work = {
    imports = [
      self.sysModules.codex
      work-common
    ];
  };
}
