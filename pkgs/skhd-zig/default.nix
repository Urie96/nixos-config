{
  lib,
  stdenvNoCC,
  fetchurl,
  makeWrapper,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "skhd-zig";
  version = "0.2.0";

  # 直接用上游 GitHub Release 里签好名的 skhd.app（arm64 tarball），不再从源码
  # 用 zig_0_16 编译：nixpkgs unstable 在 aarch64-darwin 上默认用 Clang 23，
  # 编 zig 0.16 stage1 生成的 C 代码时会因 uintptr_t* / uint64_t* 指针类型
  # 不兼容直接失败；且本仓库只有 aarch64-darwin 机器（上游也发布了 x86_64
  # 的 tarball，需要时按 hostPlatform 换成 skhd-x86_64-macos.tar.gz 即可）。
  src = fetchurl {
    url = "https://github.com/jackielii/skhd.zig/releases/download/v${finalAttrs.version}/skhd-arm64-macos.tar.gz";
    hash = "sha256-C0jY80n2tzhJ4zj+jfpdwUB39Yuu6Y4B4qp4TWchs0A=";
  };

  # tarball 顶层只有一个 skhd.app/，不设 "." 的话 unpackPhase 会自动 cd 进去。
  sourceRoot = ".";

  nativeBuildInputs = [ makeWrapper ];

  installPhase = ''
    runHook preInstall

    mkdir -p $out/Applications $out/bin
    cp -R skhd.app $out/Applications/

    # 用 wrapper 而不是 bin/ 下的软链：skhd 通过 executablePath 找同目录的
    # skhd-grabber，并且 --install-grabber / --install-service 会检查路径里
    # 有没有 `.app/Contents/MacOS/`；直接执行 bundle 里的二进制才能满足。
    makeWrapper "$out/Applications/skhd.app/Contents/MacOS/skhd" $out/bin/skhd

    runHook postInstall
  '';

  # 上游 bundle 已经带 _CodeSignature，stdenv 的 fixup（strip / 重签名）会
  # 破坏 Contents/_CodeSignature 里记录的哈希，让 macOS 认为 app 损坏。
  dontFixup = true;

  meta = {
    description = "Simple hotkey daemon for macOS (Zig implementation of skhd, upstream macOS bundle)";
    homepage = "https://github.com/jackielii/skhd.zig";
    license = lib.licenses.mit;
    mainProgram = "skhd";
    platforms = [ "aarch64-darwin" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})
