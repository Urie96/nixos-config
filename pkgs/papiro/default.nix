{
  lib,
  rustPlatform,
  fetchFromGitHub,
  fetchNpmDeps,
  nodejs,
  npmHooks,
  makeWrapper,
  poppler-utils,
}:
/*
  Papiro: self-hosted document archive (single Rust binary with embedded web UI).
  The frontend (Vite + Preact, package.json at repo root) is built first into
  web/dist, which src/main.rs embeds with include_bytes!.

  Runtime OCR is external (PAPIRO_OCR_SCRIPT); the NixOS module supplies the
  ocrmypdf/RapidOCR wrapper. poppler-utils is needed at runtime for previews
  and thumbnails (pdftoppm / pdfinfo), so wrap it into PATH.
*/
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "papiro";
  version = "0-unstable-2026-12-26";

  src = fetchFromGitHub {
    owner = "Urie96";
    repo = "papiro";
    rev = "46ec72999c60a840439db43252c181ae80d000ec";
    hash = "sha256-uowV13ov5eymqAJgyp9lqd/naqSAFjeu1SU9NXgmx5U=";
  };

  npmDeps = fetchNpmDeps {
    inherit (finalAttrs) pname version src;
    hash = "sha256-CSwsM/ziiqgzbdOsi8DXXcd+A7GNIXt6Ko61v5jK4m0=";
  };

  cargoHash = "sha256-tW3wFmuBOYd0lJ+N6H3QOksQojNFWWcDxfbBlnRfrsk=";

  nativeBuildInputs = [
    nodejs
    npmHooks.npmConfigHook
    makeWrapper
  ];

  # npmConfigHook installs node_modules during postPatch; build the UI before
  # cargo compiles the binary (which include_bytes!s web/dist).
  preBuild = ''
    # 让 libsqlite3-sys 编译 crate 自带的 sqlite（Cargo.toml 里是 bundled），
    # 不依赖 nixpkgs 的 system sqlite / pkg-config。
    unset LIBSQLITE3_SYS_USE_PKG_CONFIG ZSTD_SYS_USE_PKG_CONFIG

    npm run build
  '';

  postInstall = ''
    wrapProgram $out/bin/papiro \
      --prefix PATH : ${lib.makeBinPath [ poppler-utils ]}
  '';

  meta = {
    description = "Self-hosted document archive with OCR and instant full-text search, in a single binary";
    homepage = "https://github.com/Urie96/papiro";
    license = lib.licenses.mit;
    mainProgram = "papiro";
    platforms = [ "x86_64-linux" ];
  };
})
