# 上游 release 直接提供 Linux/macOS 的预编译二进制，编译一份 obscura 要带上
# V8 + BoringSSL（render/stealth 特性），代价太大，所以这里只做二进制封装。
#
# 上游的归档变体（README 里那张表）：
#   none               -> render + 无 stealth
#   -stealth           -> render + stealth
#   -no-render         -> 无 render + 无 stealth
#   -no-render-stealth -> 无 render + stealth
# 这里选 -stealth，和 nixpkgs 里 buildFeatures = [ "render" "stealth" ] 对齐。
#
# 归档里有两个二进制：obscura 和 obscura-worker（scrape 子命令并行时才用，
# 要求两者在同一目录），所以两个都装进 $out/bin。
#
# version 和每个平台的 hash 在 srcs.json 里，由同目录的 update.py 更新
# （nix-update 处理不了「每个 system 一个 src hash」这种情况）。
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
}:

let
  srcs = lib.importJSON ./srcs.json;

  # Nix system -> 上游归档名（不含 .tar.gz）。
  variants = {
    x86_64-linux = "x86_64-linux-stealth";
    aarch64-linux = "aarch64-linux-stealth";
    aarch64-darwin = "aarch64-macos-stealth";
  };

  system = stdenv.hostPlatform.system;
  variant = variants.${system} or (throw "obscura: 上游没有 ${system} 的 release 归档");
in
stdenv.mkDerivation {
  pname = "obscura";
  inherit (srcs) version;

  src = fetchurl {
    url = "https://github.com/h4ckf0r0day/obscura/releases/download/v${srcs.version}/obscura-${variant}.tar.gz";
    hash = srcs.hashes.${system} or (throw "obscura: srcs.json 里没有 ${system} 的 hash");
  };

  # 归档没有顶层目录，直接是 ./obscura 和 ./obscura-worker。
  sourceRoot = ".";

  # Linux 上动态链接 glibc/libgcc/libm，靠 autoPatchelfHook 把解释器和
  # libgcc_s 改到 store 里；macOS 那边由 fixupPhase 做 ad-hoc codesign。
  nativeBuildInputs = lib.optionals stdenv.hostPlatform.isLinux [ autoPatchelfHook ];
  buildInputs = lib.optionals stdenv.hostPlatform.isLinux [ stdenv.cc.cc.lib ];

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    install -Dm755 obscura $out/bin/obscura
    install -Dm755 obscura-worker $out/bin/obscura-worker
    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    $out/bin/obscura --version | grep -Fx "obscura ${srcs.version}"
    runHook postInstallCheck
  '';

  meta = {
    description = "Headless browser for AI agents and web scraping (prebuilt release binary)";
    homepage = "https://github.com/h4ckf0r0day/obscura";
    license = lib.licenses.asl20;
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
    mainProgram = "obscura";
    platforms = builtins.attrNames variants;
  };
}
