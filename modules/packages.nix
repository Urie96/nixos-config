# 从 nur-packages 搬进来的包集（`pkgs/`）。约定见 docs/packages.md：
# `pkgs/<目录名>/default.nix`，且 attr 名必须等于目录名（updater 与 nix-update 都按
# 这个对应关系工作）。
#
# 这些包**一律用 `nixpkgs-stable`（= nixos-26.11）构建**，不走 perSystem 里那份
# unstable 的 `pkgs`：
#   · 它们只跟「手动推进 nixpkgs-stable」一起重编，不会被每周的 flake.lock 更新
#     触发全量重编（modules/ci.nix 的 flake-update 也显式排除了 nixpkgs /
#     nixpkgs-stable）；
#   · 搬迁时 nixpkgs-stable 与 nur-packages 锁的是同一个 rev（dd3cfca），所以
#     drvPath 完全没变，第一次构建直接命中缓存。
# 代价是机器（unstable）和这些包（stable）各自一套 stdenv，闭包里有两份 —— 这和
# 迁移前「nur-packages input 钉 26.11」的状态完全一致，不是新增开销。
{ inputs, ... }:
{
  perSystem =
    { system, lib, ... }:
    let
      # 不套 nixos-config 的两个 overlay：stable-packages 是「把 unstable 的某些包
      # 钉回 stable」，套在 stable 上没意义；rime-ice 与这些包无关。
      pkgsStable = import inputs.nixpkgs-stable {
        inherit system;
        config.allowUnfree = true;
      };

      all = import ../pkgs { pkgs = pkgsStable; };

      # `meta.availableOn` 过滤让 `packages.<system>` 只含本 system 能构建的东西：
      # updater 靠「包名是否在这个集合里」判断它在哪个 system 发布，
      # `nix flake check` 也只求值/构建这里面的 derivation。
      buildable = lib.filterAttrs (
        _: v: lib.isDerivation v && lib.meta.availableOn pkgsStable.stdenv.hostPlatform v
      ) all;

      # 不放进 CI 的包。home-assistant 是 nixpkgs 自己的包，这里只是 re-export 给
      # modules/services/home-assistant.nix 做 override（同源 python 包才认
      # hass-sonoff-lan / hass-volc-tts），单独构建它没有意义。
      notBuiltByCi = [ "home-assistant" ];
    in
    {
      packages = buildable;

      # 原样保留完整 attrset：skills / piExtensions 是 attrset（不是 derivation），
      # 别的平台的包也在这里。与旧 flake 的 `legacyPackages` 一一对应，所以迁移
      # 引用时是纯替换（`inputs.nur-packages.legacyPackages` → `self.legacyPackages`）。
      legacyPackages = all;

      # 每个包一个 check：nixbot 构建 `checks.<system>`，构建产物进 harmonia。
      # 机器目标的 check 在 modules/checks.nix，flake-parts 会合并这两个 attrset。
      checks = builtins.removeAttrs buildable notBuiltByCi;

      # 名字和 wrapper 撞车：nix-wrapper-modules 默认把每个 wrapper 也导出成
      # `packages.<system>.<name>`，而 hacbrewpacklz 两边都有（wrapper 包住的就是
      # 这个包）。`wrappers.control_type` 默认是 "exclude"，所以这里把 wrapper 那份
      # 摘掉，让 `packages.hacbrewpacklz` 是上游包 —— updater 的「目录名 == attr
      # 名」约定才能成立。wrapper 本身仍可通过 flake.wrappers.hacbrewpacklz 使用，
      # `wrappers.hacbrewpacklz.enable` 不受影响。
      wrappers.packages.hacbrewpacklz = true;
    };
}
