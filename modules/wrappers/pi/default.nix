{ inputs, self, ... }:
let
  m = {
    imports = [ self.homeModules.ai ];
    wrappers.pi.enable = true;
    wrappers.ai.enable = true;
  };
in
{
  flake.wrappers.pi =
    { pkgs, ... }:
    let
      nur = inputs.nur-packages.legacyPackages.${pkgs.stdenv.hostPlatform.system};
    in
    {
      imports = [ self.wrapperModules.pi-base ];

      settings = {
        defaultModel = "deepseek-flash";
        defaultProvider = "deepseek";
        defaultThinkingLevel = "high";
        enabledModels = [ "deepseek/deepseek-flash" ];
        packages = with nur.piExtensions; [
          "${pi-web-access}"
        ];
        fullscreenExitOutput = "resume-hint";
      };

      skills = with nur.skills; {
        inherit
          tmux
          handoff
          teach
          writing-for-agents
          grilling
          context7-cli
          ;
      };
    };

  flake.wrappers.ai = {
    imports = [ self.wrapperModules.pi-base ];

    binName = "ai";
    filesToExclude = [ "bin/pi" ];

    settings = {
      defaultModel = "deepseek-flash";
      defaultProvider = "deepseek";
      defaultThinkingLevel = "medium";
      enabledModels = [ "deepseek/deepseek-flash" ];
    };

    addFlag = [
      [
        "--system-prompt"
        ""
      ]
      "--no-tools"
      "--no-context-files"
    ];
  };

  # pi/ai 都装进 home profile（`hm` 别名见 modules/home/home.nix），所以
  # `flake.homeModules.pi` 是唯一真正的安装模块；系统级入口只把它挂到主用户的
  # Home Manager 上，不能直接 import Home Manager 模块（会在 NixOS/system-manager
  # 里定义不存在的 `home.packages`）。
  flake.homeModules.pi = m;

  flake.nixosModules.pi = {
    hm.imports = [ self.homeModules.pi ];
  };

  flake.darwinModules.pi = {
    hm.imports = [ self.homeModules.pi ];
  };

  flake.sysModules.pi = {
    hm.imports = [ self.homeModules.pi ];
  };

  flake.droidModules.pi = {
    hm.imports = [ self.homeModules.pi ];
  };
}
