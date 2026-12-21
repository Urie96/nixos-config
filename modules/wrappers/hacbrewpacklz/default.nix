{
  self,
  ...
}:
{
  flake.wrappers.hacbrewpacklz =
    {
      config,
      lib,
      wlib,
      pkgs,
      ...
    }:
    {
      imports = [ wlib.modules.default ];

      options.keyFile = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        description = ''
          prod.keys 的路径。非 null 时每次调用自动加上 `-k <路径>`。
        '';
      };

      config = {
        package =
          lib.mkDefault
            # 上游包在 modules/packages.nix 的包集里；wrapper 自己又被
            # `wrappers.packages.hacbrewpacklz = true` 从 packages.<system> 摘掉，
            # 所以这里取 legacyPackages（完整 attrset）最直接。
            self.legacyPackages.${pkgs.stdenv.hostPlatform.system}.hacbrewpacklz;

        # 不能用 wlib 的 `flags`：flags 是前置参数，而 hacbrewpacklz 只把 args[0] 当子命令
        # （verify / details / look / compress…），见 Program.Run 的分派。前置换来的是
        #   `-k <keys> look <file>`
        # 于是子命令成了普通输入文件，程序报 "'look' not found"，并退回交互式 [C]ompress 提示。
        # 所以 `-k <keys>` 由脚本按位置插进去：有子命令就插在子命令后面，没有就放最前面。
        argv0type =
          _finalcmd:
          let
            exe = lib.escapeShellArg config.wrapperPaths.input;
          in
          if config.keyFile == null then
            ''exec -a "$0" ${exe} "$@"''
          else
            ''
              __hbpl_args=("$@")
              __hbpl_verb=""
              __hbpl_at=0
              for ((__hbpl_i = 0; __hbpl_i < ''${#__hbpl_args[@]}; __hbpl_i++)); do
                case "''${__hbpl_args[__hbpl_i]}" in
                  look|details|verify|compress|convert|extract|analyze|check|send|report|update|menu)
                    __hbpl_verb="''${__hbpl_args[__hbpl_i]}"
                    __hbpl_at=$__hbpl_i
                    break
                    ;;
                esac
              done
              case "$__hbpl_verb" in
                # 这几个不收选项：-k 会被当成要发送的文件、报告的正文或多余参数。
                send|report|update|menu)
                  exec -a "$0" ${exe} "''${__hbpl_args[@]}"
                  ;;
                # 没有子命令：按原来那样放最前面，比如构建 NSP 或 --help。
                "")
                  exec -a "$0" ${exe} -k ${config.keyFile} "''${__hbpl_args[@]}"
                  ;;
                *)
                  exec -a "$0" ${exe} "''${__hbpl_args[@]:0:__hbpl_at+1}" -k ${config.keyFile} "''${__hbpl_args[@]:__hbpl_at+1}"
                  ;;
              esac
            '';
      };
    };

  # 通用的 install 模块只负责声明 `wrappers.hacbrewpacklz.*`，
  # 真正装进 environment.systemPackages 要靠 enable 打开。
  # prod.keys 的路径也放在这里，机器配置只导入本模块，不用再写一遍。
  flake.nixosModules.hacbrewpacklz = {
    # Switch 的 prod.keys 是明文常量，直接随本文件提交（同目录的 prod.keys），
    # 不再走 clan vars / sops-nix。
    # 用 builtins.path 把文件单独拷进 store：直接 toString ./prod.keys 会得到
    # flake 源码目录里的路径（...-source/modules/...），那个源码 store path 一旦被 GC，
    # 脚本里的路径就悬空了，运行时报 "Keyset file ... not found"。
    wrappers.hacbrewpacklz.enable = true;
    wrappers.hacbrewpacklz.keyFile = ./prod.keys;
  };
}
