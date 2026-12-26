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
  Papiro: self-hosted document archive (Rust API + Vite/Preact web UI).
  The frontend (package.json at repo root) is built into web/dist and installed
  to share/papiro/web; nginx serves it directly, while the Rust binary only
  exposes the API, MCP, OAuth and public share endpoints.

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

  # npmConfigHook installs node_modules during postPatch; build the UI so it can
  # be installed to share/papiro/web for nginx.
  preBuild = ''
    # 让 libsqlite3-sys 编译 crate 自带的 sqlite（Cargo.toml 里是 bundled），
    # 不依赖 nixpkgs 的 system sqlite / pkg-config。
    unset LIBSQLITE3_SYS_USE_PKG_CONFIG ZSTD_SYS_USE_PKG_CONFIG

    npm run build
  '';

  postInstall = ''
    mkdir -p $out/share/papiro/web
    cp -r web/dist/. $out/share/papiro/web/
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
