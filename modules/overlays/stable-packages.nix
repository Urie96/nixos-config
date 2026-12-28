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
    # mcp-nixos 在 unstable 依赖的 fastmcp 3.4.7 测试失败（test_oauth_proxy_storage）。
    "mcp-nixos"
    # rea 7.2.0 的构建脚本需要 Node <26 的 stripTypeScriptTypes transform 模式，
    # 而 unstable 默认 nodejs 已经升到 26；stable 的 rea 6.9.0 没有这个问题。
    "rea"
    # llama.cpp 1.2.0 的 Vulkan 构建会通过 FetchContent 联网下载 shaderc 源码，
    # 沙箱内无法构建；stable 的 1.0.0 仍用 nixpkgs 提供的 shaderc。
    # 只钉 llama-cpp-vulkan（它内部自带 stable 的 llama-cpp），不要钉顶层的
    # `llama-cpp`：whisper-cpp（被 ffmpeg-full 依赖，stash.service 的 PATH 用）
    # 会跟着改用它构建，输出 hash 与 Hydra 缓存不一致，导致 whisper-cpp 和
    # ffmpeg-full 都要本地重编。
    "llama-cpp-vulkan"
    # interactive-html-bom 2.13.0 的 pyproject 元数据名是 InteractiveHtmlBom，
    # 与 derivation 的 pname interactive-html-bom 对不上，pythonMetadataCheckPhase
    # 在 Python 3.14 下会失败；stable 的 2.12.0 已缓存可直接用。
    "interactive-html-bom"
    # unstable 的 herdr 0.9.5 在 aarch64-darwin 上没有二进制缓存（它依赖的
    # unstable zig_0_16 在 darwin 上因为 Clang 23 编译失败，Hydra 也就没有
    # herdr 产物），会拉去本地从头编。stable 里是同一个 0.9.5，但用 Clang 21
    # 编的 zig_0_16、产物在 cache.nixos.org 上有，直接钉 stable 即可命中缓存。
    "herdr"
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
