{ self, ... }:
let
  # pi 走上游 home-manager 的 `programs.pi-coding-agent`。那个模块管 enable /
  # package / extraPackages / configDir / settings / keybindings / models /
  # context / appendSystem，但不认识 `mcp.json`、`themes/`、`skills/`、
  # `prompts/` 这四类文件（以前的 wrapper 是整个 config 目录自己拼的），
  # 所以在同一个选项命名空间下把它们补上。
  homeModule =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.programs.pi-coding-agent;
      jsonFormat = pkgs.formats.json { };

      # 把一个 skill 落成含 SKILL.md 的目录：内联文本 / 单个文件生成
      # SKILL.md，目录则原样符号链接过去。
      mkSkillDir =
        content:
        if lib.isPath content then
          if lib.pathIsDirectory content then
            content
          else
            pkgs.writeTextDir "SKILL.md" (builtins.readFile content)
        else if lib.hm.strings.isPathLike content then
          pkgs.runCommandLocal "pi-skill" { } ''
            source=${lib.escapeShellArg "${content}"}
            if [[ -d "$source" ]]; then
              ln -s "$source" "$out"
            elif [[ -f "$source" ]]; then
              mkdir -p "$out"
              cp "$source" "$out/SKILL.md"
            else
              echo "pi skill source '$source' is neither a file nor a directory" >&2
              exit 1
            fi
          ''
        else
          pkgs.writeTextDir "SKILL.md" content;
    in
    {
      options.programs.pi-coding-agent = {
        mcp = lib.mkOption {
          type = jsonFormat.type;
          default = { };
          description = ''
            Content of `mcp.json` in {option}`programs.pi-coding-agent.configDir`.
            MCP servers go under `mcpServers`, each entry either
            `{ command, args, env, cwd }` (stdio) or `{ url, headers }`
            (streamable HTTP).
          '';
          example = {
            mcpServers.filesystem = {
              command = "npx";
              args = [
                "-y"
                "@modelcontextprotocol/server-filesystem"
                "."
              ];
            };
          };
        };

        themes = lib.mkOption {
          type = lib.types.attrsOf lib.types.path;
          default = { };
          description = ''
            User themes, written to `themes/<name>.json` in
            {option}`programs.pi-coding-agent.configDir`. The attribute name is
            the theme name used by the `theme` setting (without `.json`).
          '';
        };

        skills = lib.mkOption {
          type = lib.types.attrsOf (lib.types.either lib.types.lines lib.types.path);
          default = { };
          defaultText = lib.literalExpression "{ }";
          description = ''
            Custom skills for Pi, following the
            [Agent Skills specification](https://agentskills.io/specification).

            Each skill is symlinked to `skills/<name>` in
            {option}`programs.pi-coding-agent.configDir`, where the attribute
            name is the directory name. The value is either:

            - inline {file}`SKILL.md` content ({type}`lines`),
            - a path to an existing {file}`SKILL.md` file, or
            - a path to a skill directory (the directory holding
              {file}`SKILL.md`), symlinked as-is.

            For skills shipped by a package, point at the skill directory
            inside it rather than at the package root, e.g.
            {file}`"''${pkgs.agent-browser}/skills/agent-browser"`.
          '';
          example = lib.literalExpression ''
            {
              pdf-processing = '''
                ---
                name: pdf-processing
                description: Extract text and tables from PDF files. Use when working with PDF files.
                ---

                Use pdfplumber to extract text from PDFs.
              ''';
              agent-browser = "''${pkgs.agent-browser}/skills/agent-browser";
            }
          '';
        };

        prompts = lib.mkOption {
          type = lib.types.attrsOf (lib.types.either lib.types.path lib.types.lines);
          default = { };
          description = ''
            Prompt templates, written to `prompts/<name>` in
            {option}`programs.pi-coding-agent.configDir`. The attribute name is
            the file name, including the `.md` suffix.
          '';
        };
      };

      config = lib.mkIf cfg.enable {
        home.file = lib.mkMerge [
          (lib.mkIf (cfg.mcp != { }) {
            "${cfg.configDir}/mcp.json".source = jsonFormat.generate "pi-coding-agent-mcp.json" cfg.mcp;
          })

          (lib.mapAttrs' (
            name: value: lib.nameValuePair "${cfg.configDir}/themes/${name}.json" { source = value; }
          ) cfg.themes)

          (lib.mapAttrs' (
            name: content:
            lib.nameValuePair "${cfg.configDir}/skills/${name}" {
              source = mkSkillDir content;
            }
          ) cfg.skills)

          (lib.mapAttrs' (
            name: value:
            lib.nameValuePair "${cfg.configDir}/prompts/${name}" (
              if lib.hm.strings.isPathLike value then { source = value; } else { text = value; }
            )
          ) cfg.prompts)
        ];
      };
    };
in
{
  # Home Manager 入口：pi 的配置和二进制都在 home profile，
  # `programs.pi-coding-agent` 是上游模块自带的选项树。
  flake.homeModules.pi =
    {
      lib,
      pkgs,
      ...
    }:
    let
      nur = self.legacyPackages.${pkgs.stdenv.hostPlatform.system};
    in
    {
      imports = [ homeModule ];

      # rea（逆向工程 CLI + MCP）不在这里顺带安装：要用的机器自己 import
      # `flake.{nixos,darwin,sys}Modules.rea`（见 modules/features/rea.nix）。
      home.packages = with pkgs; [
        nur.obscura
        agent-browser
        lark-cli
      ];

      programs.pi-coding-agent = {
        enable = true;

        # Node 入口（useBun = false）：Bun 编译出来的单文件二进制要求更新的
        # CPU 指令集，Node 版没有这个限制。
        package = self.inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.pi.override {
          useBun = false;
        };

        # 通用默认值。scene 用 lib.mkForce 覆盖：这些是 json 里的叶子值
        # （字符串/列表），不是能递归合并的 attrset。
        settings = {
          defaultModel = "DeepSeek-Flash";
          defaultProvider = "minimax-cn";
          defaultThinkingLevel = "high";
          enabledModels = [
            "minimax-cn/DeepSeek-Flash"
            "deepseek/deepseek-flash"
            "minimax-cn/MiniMax-M4"
          ];
          theme = "catppuccin-mocha";
          packages = [
            "${nur.piExtensions.juicesharp-rpiv-web-tools}"
            "${nur.piExtensions."amaster.ai-pi-image-gen"}"
            "${./extensions/notify.ts}"
          ];
          fullscreenExitOutput = "resume-hint";

          # 生图：pi-image-gen 扩展（npm @amaster.ai/pi-image-gen，见
          # pkgs/piExtensions）注册一个 image_generate 工具，直接 POST
          # <baseUrl>/images/generations。这里把它指向本机的 ark-proxy，走
          # Agent Plan 的 seedream（吃套餐额度，不用另配 AK/SK）。
          #
          # model 用官方版本化 id：Agent Plan 网关对
          # doubao-seedream-5-5-261028 和 doubao-seedream-5.5 都认，但扩展的
          # 内置目录里只有前者，用它能白拿 size 契约（1K/1.5K/2K、最小 921600
          # 像素）；扩展内置的 `seedream-5.5` 是它自己的网关别名，本网关不认。
          #
          # baseUrl / apiKey 用扩展的 $VAR 插值：ARK_PROXY_BASE_URL 由 aurora
          # devenv 提供（没有时回落到本机默认端口），ARK_PROXY_TOKEN 由 fish 的
          # shellInit 从 ~/.cache/ark-proxy/token 读出导出（见
          # modules/features/fish）。
          "pi-image-gen" = {
            defaultModel = "doubao-seedream-5-5-261028";
            providers.ark = {
              baseUrl = "\${ARK_PROXY_BASE_URL:-http://127.0.0.1:18222/v1}";
              apiKey = "\${ARK_PROXY_TOKEN}";
            };
          };

          compaction.modelOverrides = {
            "deepseek/deepseek-flash" = {
              reserveTokens = 600000;
            };
            "minimax-cn/DeepSeek-Flash" = {
              reserveTokens = 600000;
            };
          };
        };

        keybindings = {
          "app.interrupt" = [ "ctrl+c" ];
          "app.clear" = [ ];
          "tui.altScreen.previousPrompt" = [ "alt+ctrl+j" ];
          "tui.altScreen.nextPrompt" = [ "alt+ctrl+l" ];
          "tui.editor.cursorRight" = [ "right" ]; # 默认还包含ctrl+f
          "tui.altScreen.search" = [ "ctrl+f" ];
          "tui.altScreen.top" = [ "alt+ctrl+i" ];
          "tui.altScreen.bottom" = [ "alt+ctrl+k" ];
        };

        themes.catppuccin-mocha = ./themes/catppuccin-mocha.json;
        appendSystem = ./APPEND_SYSTEM.md;

        prompts = builtins.mapAttrs (n: _: ./prompts + "/${n}") (
          lib.filterAttrs (_: type: type == "regular") (builtins.readDir ./prompts)
        );

        skills =
          lib.genAttrs [
            "tmux"
            "handoff"
            "teach"
            "writing-for-agents"
            "grilling"
            "context7-cli"
            "ui-ux-pro-max"
            "skill-creator"
            "diagram-design"
            "ffmpeg-skill"
          ] (name: "${nur.skills.${name}}/skills/${name}")
          // {
            agent-browser = "${pkgs.agent-browser}/skills/agent-browser";
            lark-cli = nur.skills.lark-cli.override { lark-cli = pkgs.lark-cli; };
          };

        mcp.mcpServers = {
          obscura = {
            # 写绝对路径，不依赖 PATH：mcp server 由 pi 自己 spawn，不受
            # 交互 shell 的 PATH 影响，免得 pi 从别处启动时找不到。
            command = "${nur.obscura}/bin/obscura";
            args = [
              "mcp"
              "--allow-private-network"
            ];
            description = "Headless Playwright browser for JS-rendered, login-gated or interactive pages: click/fill, cookies, screenshots/PDF, network+console capture, CSS-selector extraction. Plain URLs: web_fetch.";
          };
          nixos = {
            command = "${pkgs.mcp-nixos}/bin/mcp-nixos";
            description = "Use this server for any question about nixpkgs packages, NixOS / home-manager / nix-darwin / nixvim / NVF options, flakes, FlakeHub, channels, the binary cache, store paths, or the NixOS wiki and nix.dev docs.";
          };
        };
      };

      # rpiv-web-tools 的 SearXNG 后端 + 关掉 pi 启动时对 pi.dev 的请求
      # （版本检查 + 模型目录刷新）。环境变量优先于
      # ~/.config/rpiv-web-tools/config.json，所以这里声明一次就够了，
      # `/web-tools` 写出来的文件不会盖掉这两个值。
      #
      # SEARXNG_API_KEY 不在这里：它来自 modules/features/api-keys.nix 的 clan
      # 共享 vars（`set -gx` 进 fish，所有机器同一份），服务端由 nginx 校验。
      # 注意 provider 只支持 `Authorization: Bearer`，所以搜索端不要改成 basic auth。
      # PI_TELEMETRY=0 / PI_SKIP_VERSION_CHECK=1 已经由 llm-agents 的 package
      # wrapper 设好（见该 package.nix 的 postInstall），上游 HM 模块没有 env
      # 选项，所以剩下的要自己加。
      home.sessionVariables = {
        WEB_SEARCH_PROVIDER = "searxng";
        SEARXNG_URL = "https://search.lubui.com:8443";
      };
    };

  # 系统级入口只把主用户的 Home Manager 挂上（`hm` 别名见 modules/home/home.nix），
  # 不能直接 import Home Manager 模块（会在 NixOS/system-manager 里定义不存在的
  # `home.packages`）。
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
