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
# 机器定义只写一次（modules/machines/devbox.nix、modules/machines/nix-on-droid.nix）：
#
#   flake.clanVarsOnlyMachines.devbox.clan.core.vars.generators =
#     self.legacyPackages.x86_64-linux.systemConfigs.devbox.config.clan.core.vars.generators;
#
# 也就是「从哪读」由机器文件自己写清楚（perSystem 输出本来就按 system 分，路径里
# 已经带了 system）。本文件把这段原样塞进同名的假 NixOS 机器交给 clan。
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
# 消费侧：flake.lib.clanVars.sopsSecretsFor（直接从 generator 声明算，不看 vars/ 目录）
#
#   self.lib.clanVars.sopsSecretsFor "devbox" config.clan.core.vars.generators
{
  self,
  lib,
  config,
  ...
}:
let
  machines = config.flake.clanVarsOnlyMachines;

  # 「只登记不消费」的 generator 骨架。
  #
  # 原来是 `lazyAttrsOf deferredModule`：整段片段不求值，只有 clan 的假机器才展开。
  # 代价是 system-manager 侧读不到 `files.<file>.owner`，没法按 generator 里的
  # 声明去配 sops.secrets。这里改成只带 freeformType 的 submodule：声明被求值成
  # 普通 attrset（原样保留、不校验），于是 owner/group/mode 可读；搬到假机器时
  # 它就是普通的模块定义，clan 的 interface 再照旧展开/校验。
  generatorType = lib.types.lazyAttrsOf (
    lib.types.submodule {
      freeformType = lib.types.attrs;
    }
  );

  # 假机器的公共部分。全部 mkDefault，机器自己可以覆盖。
  #
  # hostPlatform 默认 x86_64-linux：generator 脚本（finalScript）用它自己的
  # `config.pkgs` 构建，而脚本是在**运行 `clan vars generate` 的机器**上执行的，
  # 所以这里要跟部署机架构一致，而不是目标机器的架构。别为了「匹配目标」把它改成
  # aarch64 —— 那只会让 x86_64 部署机需要 binfmt 模拟（home-server 上配了
  # boot.binfmt.emulatedSystems，但没必要走这条路）。
  #
  # 注意：声明里如果自己引用了目标机器的 `pkgs`（例如
  # `runtimeInputs = with pkgs; [ nix ]` 写在 aarch64 机器的模块里），那部分闭包
  # 仍然是目标架构的，运行时照样需要 binfmt/远端构建。
  #
  # 不需要声明 my.mainUser.name：generator 声明在真实机器的 config 里求值（
  # freeform skeleton），引用 `config.my.mainUser.name` 的地方已经拿到真实值，
  # 搬进假机器的是求值后的普通 attrset。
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

in
{
  # 给 system-manager 的模块系统声明一个「只声明不消费」的 option：服务模块照
  # NixOS 的写法写 clan.core.vars.generators，上面会把它搬进假机器。
  # 由 flake.sysModules.base 统一 import（modules/scene/base.nix）。
  flake.sysModules.common = {
    # 重复 import 时按 key 去重（否则 option 会被声明多次）
    key = "clan-vars";

    options.clan.core.vars.generators = lib.mkOption {
      type = generatorType;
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
  flake.droidModules.common = {
    # 重复 import 时按 key 去重（否则 option 会被声明多次）
    key = "clan-vars";

    options.clan.core.vars.generators = lib.mkOption {
      type = generatorType;
      default = { };
      description = ''
        nix-on-droid 侧声明的 clan vars generator（写法同 NixOS）。声明会被
        flake.clanVarsOnlyMachines.<机器> 搬进同名的假 clan 机器，droid 自己只是
        登记，不参与生成或解密。
      '';
    };
  };

  # 机器文件给的就是假机器的模块片段（通常只有 clan.core.vars.generators），
  # 和护栏拼在一起即成一台假 NixOS 机器。
  flake.clan.machines = lib.mapAttrs (_: cfg: {
    imports = [
      fakeMachineBase
      cfg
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
    # 直接从 `clan.core.vars.generators` 声明算 sops-nix 的声明，**不看 vars/ 目录**：
    #
    #   · 文件名 = 显式 `files.<f>` ∪ `prompts.<f>.persist = true`（clan 会为前者
    #     自动建同名 file）；
    #   · `share` 默认 false → `shared/<gen>` / `per-machine/<机器>/<gen>`；
    #   · 只有 `secret`（默认 true）、`deploy`（默认 true）、
    #     `neededFor ∈ {services, users}` 的文件才成为 sops.secret；
    #   · owner/group/mode 同样从 `files.<f>` 取，没声明就用 sops-nix 默认值。
    #
    # 这里刻意**不**用 `builtins.pathExists` 过滤：声明了 generator 但忘了
    # `clan vars generate` 时，sops-nix 的 validateSopsFiles 会在 eval 阶段
    # hashFile 失败，构建直接挂；文件在但机器不是 recipient 时，则会在激活时
    # sops-install-secrets 解不开。两种情况都不静默。
    sopsSecretsFor =
      machine: generators:
      let
        # 声明里的文件名（显式 files + persist 的 prompts）。
        filesOf =
          gen:
          let
            declared = lib.attrNames (gen.files or { });
            prompted = lib.filter (name: (gen.prompts or { }).${name}.persist or false) (
              lib.attrNames (gen.prompts or { })
            );
          in
          declared ++ lib.filter (name: !(builtins.elem name declared)) prompted;

        secretsOf =
          genName:
          let
            gen = generators.${genName};
            rel = if gen.share or false then "shared/${genName}" else "per-machine/${machine}/${genName}";
          in
          lib.concatMap (
            file:
            let
              meta = (gen.files or { }).${file} or { };
              secret = meta.secret or true;
              deploy = meta.deploy or true;
              neededFor = meta.neededFor or "services";
            in
            lib.optional (secret && deploy && (neededFor == "services" || neededFor == "users")) {
              name = "vars/${rel}/${file}";
              sopsFile = "${self}/vars/${rel}/${file}/secret";
              inherit meta;
            }
          ) (filesOf gen);
      in
      lib.listToAttrs (
        map (
          s:
          lib.nameValuePair s.name (
            {
              inherit (s) sopsFile;
              format = "binary";
            }
            // lib.optionalAttrs (s.meta ? owner) { inherit (s.meta) owner; }
            // lib.optionalAttrs (s.meta ? group) { inherit (s.meta) group; }
            // lib.optionalAttrs (s.meta ? mode) { inherit (s.meta) mode; }
          )
        ) (lib.concatMap secretsOf (lib.attrNames generators))
      );
  };
}
