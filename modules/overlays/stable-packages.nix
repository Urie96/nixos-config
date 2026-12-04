{
  inputs,
  lib,
  ...
}:
let
  # 固定到 nixpkgs-stable（nixos-26.11）的包名单（顶层属性名）。要加新包只改这个列表。
  #
  # 整包替换而不是 override：这些包一般带一整套运行时闭包（Python 应用是
  # python + 依赖，yazi 带 shared libs），新旧 nixpkgs 混搭会在加载阶段炸掉，
  # 所以包本身必须整体来自 nixpkgs-stable。
  #
  # 被固定的包在 nixpkgs-stable 里必须对每个目标平台都存在
  # （x86_64-linux / aarch64-linux / aarch64-darwin），否则求值会直接报错。
  #
  # 注意 noctalia 不能钉：nixos-26.11 起 v4 的 quickshell 版 `noctalia-shell`
  # 已从 nixpkgs 删除（只剩抛异常的 alias），稳定版里只有 v5 的 C++ 重写
  # `noctalia`（二进制和 CLI 都变了，见 modules/scene/desktop.nix）。
  pinnedPackages = [
    "todoman"
    "khal"
    # 上游 python3.14-diff-cover 10.5.1 的 HTML 对比测试失败（6 failed），
    # 连带 sqlfluff 无法构建，导致 system-path 构建失败。等上游修好再放出来。
    "sqlfluff"
    "yabai" # 每次升级签名都要变，避免每次升级都重新授权
  ];

  # 只替换这几个属性，pre/post 都取当前 nixpkgs 的对应包，
  # 避免跨 nixpkgs 版本引用闭包。
  pinFromStableNixpkgs =
    prev:
    let
      stable = inputs.nixpkgs-stable.legacyPackages.${prev.stdenv.hostPlatform.system};
    in
    lib.genAttrs pinnedPackages (name: stable.${name});
in
{
  flake.overlays.stable-packages = _final: prev: pinFromStableNixpkgs prev;

  # 不要在这里导出 `packages.<name>`：nix-wrapper-modules 已经把每个 wrapper
  # 暴露成 `packages.<name>`（如 packages.todoman / packages.yazi），
  # 重复定义会报 "defined multiple times"。
  # 验证：`nix build .#todoman`、`nix build .#yazi`。
}
