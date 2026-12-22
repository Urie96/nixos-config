{ self, ... }:
{
  # rea：逆向工程 CLI（pi 的 rea MCP server 就是它的 `rea mcp`）刻意不进 base。
  # 只在需要的机器上 import —— 这台常规闭包 512 MiB；再挂 Ghidra 分析引擎
  # +1.8 GiB；而且会给 pi 加 263 个 MCP 工具 schema，每次会话都进 context。
  #
  #   imports = with self.nixosModules; [ rea ];   # 或 darwinModules / sysModules
  #
  # 装什么：rea CLI 进 home profile、pi 的 mcp.json 挂 rea server、
  # reverse-engineer-anything skill。依赖 base 里的 pi 模块。
  flake.homeModules.rea =
    {
      lib,
      pkgs,
      ...
    }:
    let
      # 分析引擎（Ghidra）只有 x86_64 / darwin 才挂：nixpkgs 的 ghidra-12.2
      # 目录布局正好被 rea 接受（<dir>/Ghidra/application.properties +
      # <dir>/support/analyzeHeadless），它的闭包里自带 JDK 25。
      # aarch64-linux 上 JVM 反编译没有实用价值，不开。
      withGhidra = pkgs.stdenv.hostPlatform.isx86_64 || pkgs.stdenv.hostPlatform.isDarwin;

      # 环境变量焊在二进制上（wrapProgram），而不是只写进 pi 的 mcp.json：
      # mcp.json 的 env 只对 pi spawn 的那个 MCP 进程生效，而 `rea` 还会被
      # 直接调用（bash 里手敲、agent 用 bash 工具跑），那些场景不经过 mcp.json。
      # 用 --set-default 而不是 --set，需要时仍可在 shell 里覆盖。
      #
      # 不设这两个变量 rea 也能用全部非反编译能力（inspect_*、APK / 固件 /
      # JS bundle / adb / frida 等），只是需要 provider 的调用
      # （decompile、xrefs…）会返回 provider_unavailable。
      rea =
        if withGhidra then
          pkgs.symlinkJoin {
            name = "rea-${pkgs.rea.version}";
            paths = [ pkgs.rea ];
            nativeBuildInputs = [ pkgs.makeWrapper ];
            postBuild = ''
              wrapProgram $out/bin/rea \
                --set-default GHIDRA_INSTALL_DIR ${pkgs.ghidra}/lib/ghidra \
                --set-default JAVA_HOME ${pkgs.jdk25}
            '';
          }
        else
          pkgs.rea;
    in
    {
      home.packages = [
        rea
        pkgs.ghidra
      ];

      programs.pi-coding-agent = {
        skills.reverse-engineer-anything = "${rea}/lib/node_modules/rea-agents/skills/reverse-engineer-anything";

        mcp.mcpServers.rea = {
          command = "${rea}/bin/rea";
          args = [ "mcp" ];
          description = "Reverse-engineer shipped artifacts: decompile native binaries (Mach-O/PE/ELF), APKs, firmware, managed code, web/Electron bundles; trace runtime behavior; compare versions. Use when source is unavailable.";
        };
      };
    };

  # 主机入口只把主用户的 Home Manager 挂上（`hm` 别名见 modules/home/home.nix）。
  flake.nixosModules.rea = {
    hm.imports = [ self.homeModules.rea ];
  };

  flake.darwinModules.rea = {
    hm.imports = [ self.homeModules.rea ];
  };

  flake.sysModules.rea = {
    hm.imports = [ self.homeModules.rea ];
  };
}
