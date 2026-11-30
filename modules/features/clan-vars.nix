# 「非 clan 机器（system-manager / nix-on-droid / …）怎样用 clan vars」的统一封装。
#
# 为什么需要假机器：clan 的 vars 生成器必须挂在某台 clan 机器上才有元数据可求值
# （选择器是 clanInternals.machines.<system>.<machine>.config.clan.core.vars.*），
# 而 machineClass 只有 nixos / darwin，所以 devbox 这类机器自己当不了宿主。
#
# 用法（devbox 就是这样）：generator 声明和 NixOS 上完全一样，直接写在**消费它的
# sysModule** 里，不需要碰 flake.clanVarsOnlyMachines：
#
#   flake.sysModules.niks3-work = { config, ... }: {
#     clan.core.vars.generators.niks3.prompts.token = { persist = true; ... };
#     services.niks3 = { ... };
#   };
#
# （`clan.core.vars.generators` 这个 option 由 flake.sysModules.base 统一 import。）
#
# 机器定义只写一次（modules/machines/devbox/default.nix）：
#
#   flake.clanVarsOnlyMachines.devbox = { system = "x86_64-linux"; };
#
# 本文件随后去 config.allSystems.<system> 里读那台机器的
# `clan.core.vars.generators`（值还是 deferredModule 片段，不会被 system-manager
# 求值），原样塞进同名的假 NixOS 机器交给 clan。
#
# 本文件负责其余全部样板：
#   clan.machines.<名字>              = 从 sysModule 搬来的 generators + 下面的护栏
#   clan.inventory.machines.<名字>    = 带说明的 inventory 条目
#   clan.inventory.tags.all           排除它（不拿 tag 派发的 sshd / urie-user 等服务，
#                                     否则 eval 会依赖 vars/per-machine/<机器>/openssh/*.pub，
#                                     变成「必须先 generate 才能 eval」）
#
# 护栏（保证这台假机器永不构建、永不部署）：
#   · hostPlatform / stateVersion 默认值，fileSystems 和 bootloader 占位（满足 NixOS
#     断言，永远不会生效）
#   · requireExplicitUpdate → `clan machines update`（不带机器名）跳过它
#   · 没有 deploy.targetHost → modules/ci.nix 的 deploy/publish 效果（按 targetHost 过滤）
#     和显式 update 都碰不到任何真机器
#   · 不进 modules/checks.nix 的 targets → nix flake check / CI 不构建它
#
# 消费侧：flake.lib.clanVars（判断标准就是 clan 自己用的标记 —— secret 目录下存在
# machines/<机器> symlink；NixOS 侧对旧 sops/secrets 用的也是 readDir + symlink 判断）
#
#   self.lib.clanVars.for "devbox"             # { "vars/..." = "<加密文件路径>"; }
#   self.lib.clanVars.sopsSecretsFor "devbox"  # 直接喂给 sops.secrets
{ self, lib, config, ... }:
let
  machines = config.flake.clanVarsOnlyMachines;

  # 假机器的公共部分。全部 mkDefault，机器自己可以覆盖 —— 比如 aarch64 机器要改
  # nixpkgs.hostPlatform。注意 generator 脚本是在**运行 clan 的机器**上执行的，
  # 跨架构需要 binfmt 模拟（home-server 上配了 boot.binfmt.emulatedSystems）。
  fakeMachineBase =
    { lib, ... }:
    {
      nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
      system.stateVersion = lib.mkDefault "26.11";
      fileSystems."/" = lib.mkDefault {
        device = "/dev/null";
        fsType = "ext4";
      };
      boot.loader.grub.devices = lib.mkDefault [ "/dev/null" ];
      clan.core.deployment.requireExplicitUpdate = lib.mkDefault true;
    };

  # clan 的 vars 目录结构：
  #   vars/shared/<gen>/<file>/{secret, machines/<机器>, users/...}
  #   vars/per-machine/<机器>/<gen>/<file>/{...}
  dirsIn =
    dir:
    lib.filterAttrs (_: t: t == "directory") (
      if builtins.pathExists dir then builtins.readDir dir else { }
    );

  collect =
    machine: idPrefix: genRoot:
    lib.foldl' lib.mergeAttrs { } (
      lib.mapAttrsToList (
        gen: _:
        lib.foldl' lib.mergeAttrs { } (
          lib.mapAttrsToList (
            file: _:
            let
              dir = "${genRoot}/${gen}/${file}";
            in
            lib.optionalAttrs
              (
                builtins.pathExists "${dir}/machines/${machine}"
                && builtins.pathExists "${dir}/secret"
              )
              {
                "vars/${idPrefix}${gen}/${file}" = "${dir}/secret";
              }
          ) (dirsIn "${genRoot}/${gen}")
        )
      ) (dirsIn genRoot)
    );

  clanVarsFor =
    machine:
    (collect machine "shared/" "${self}/vars/shared")
    // (collect machine "per-machine/${machine}/" "${self}/vars/per-machine/${machine}");
in
{
  options.flake.clanVarsOnlyMachines = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        options = {
          system = lib.mkOption {
            type = lib.types.str;
            default = "x86_64-linux";
            description = ''
              从 `config.allSystems.<system>`（flake-parts 的 perSystem 配置）里读
              generator 声明。默认对应 system-manager 机器。
            '';
          };

          from = lib.mkOption {
            type = lib.types.nullOr (lib.types.listOf lib.types.str);
            default = null;
            description = ''
              generator 声明相对 `allSystems.<system>` 的属性路径。
              null = `legacyPackages.systemConfigs.<机器>.config.clan.core.vars.generators`
              （system-manager 默认位置）；nix-on-droid 之类的机器可以显式指定。
            '';
          };

          module = lib.mkOption {
            type = lib.types.deferredModule;
            default = { };
            description = ''
              额外的 NixOS 模块声明。一般不需要 —— generators 直接写在消费它的
              sysModule 里（和 NixOS 上的 clan 写法一样），本文件会自动搬过来。
            '';
          };
        };
      }
    );
    default = { };
    description = ''
      只在 clan 里用来生成/授权 vars 的「假机器」：键是机器名（= clan 机器名 =
      真实机器自己的名字）。

      generator 声明不写在这里，而是和 NixOS 一样写在**消费它的 sysModule** 里：

        flake.sysModules.niks3-work = { config, ... }: {
          clan.core.vars.generators.niks3.prompts.access-key = { ... };
          services.niks3 = { ... };
        };

      本文件把那个 sysModule 声明出来的 `clan.core.vars.generators` 原样搬进同名
      的假 NixOS 机器（`deferredModule`，不会被 system-manager 求值），并补齐全
      部样板：clan 机器定义、inventory 条目、tags 排除、NixOS 断言占位、
      requireExplicitUpdate —— 假机器永远不会被构建或部署。

      `share = false`（默认）→ `vars/per-machine/<机器>/…`，`share = true` →
      `vars/shared/…`。生成 / 轮换：`clan vars generate <机器> [-g <名字>]`；
      新加入一个别人已声明的共享 generator 后跑 `clan vars fix <机器>`。
      消费侧（sops path）用 `self.lib.clanVars`。
    '';
    example = lib.literalExpression ''
      { devbox = { }; }
    '';
  };

  config =
    let
      generatorsPath =
        name: cfg:
        if cfg.from != null then
          cfg.from
        else
          [
            "legacyPackages"
            "systemConfigs"
            name
            "config"
            "clan"
            "core"
            "vars"
            "generators"
          ];
    in
    {
      # 给 system-manager 的模块系统声明一个「只声明不消费」的 option：服务模块照
      # NixOS 的写法写 clan.core.vars.generators，值是模块片段（deferredModule），
      # 上面会把它搬进假机器，system-manager 自己不求值。
      # 由 flake.sysModules.base 统一 import（modules/scene/base.nix）。
      flake.sysModules.clan-vars = {
        # 重复 import 时按 key 去重（否则 option 会被声明多次）
        key = "clan-vars";

        options.clan.core.vars.generators = lib.mkOption {
          type = lib.types.lazyAttrsOf lib.types.deferredModule;
          default = { };
          description = ''
            devbox 这类非 clan 机器的 clan vars generator 声明（写法同 NixOS）。
            声明会被 flake.clanVarsOnlyMachines.<机器> 搬进同名的假 clan 机器，
            system-manager 侧只是登记，不会自己生成或读取 secret。
          '';
        };
      };

      # droid 版本（nix-on-droid 的 module system，class = nixOnDroid）：「只声明
      # 不消费」的同一个骨架，让 droid 模块里可以照 NixOS 的写法声明 generator，
      # 再由 flake.clanVarsOnlyMachines.nix-on-droid 的 `from` 搬进假机器。
      # droid 自己不会生成或读取 secret，只有 clan CLI 通过假机器做。
      flake.droidModules.clan-vars = {
        # 重复 import 时按 key 去重（否则 option 会被声明多次）
        key = "clan-vars";

        options.clan.core.vars.generators = lib.mkOption {
          type = lib.types.lazyAttrsOf lib.types.deferredModule;
          default = { };
          description = ''
            nix-on-droid 侧声明的 clan vars generator（写法同 NixOS）。声明会被
            flake.clanVarsOnlyMachines.<机器> 搬进同名的假 clan 机器，droid 自己只是
            登记，不参与生成或解密。
          '';
        };
      };

      flake.clan.machines = lib.mapAttrs (name: cfg: {
        imports = [
          fakeMachineBase
          cfg.module
          {
            # 从对应机器的 perSystem 配置里把 generator 声明原样转交（见上面 option 说明）
            clan.core.vars.generators = lib.getAttrFromPath (generatorsPath name cfg) config.allSystems.${
              cfg.system
            };
          }
        ];
      }) machines;

      flake.clan.inventory.machines = lib.mapAttrs (_: _: {
        description = "假的 clan 机器：只用来给真实的同名机器生成/授权 clan vars，永不部署";
      }) machines;

      flake.clan.inventory.tags.all = lib.mkForce (
        lib.filter (n: !(builtins.elem n (builtins.attrNames machines))) (
          builtins.attrNames config.flake.clan.inventory.machines
        )
      );

      flake.lib.clanVars = {
        # 这台机器能解的 clan vars secret：{ "vars/<rel_dir>/<gen>/<file>" = 加密文件路径; }
        for = clanVarsFor;

        # 上面那套直接翻译成 sops-nix 的声明（clan 的 secret 文件是 {"data": ...}
        # 信封，所以 format = "binary"）。注意 owner/group/mode 用 sops-nix 默认值，
        # 需要别的属主时在消费方用 sops.templates。
        sopsSecretsFor =
          machine:
          lib.mapAttrs (_: path: {
            sopsFile = path;
            format = "binary";
          }) (clanVarsFor machine);
      };
    };
}
