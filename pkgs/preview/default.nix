{
  rustPlatform,
  fetchFromGitHub,
}:
rustPlatform.buildRustPackage {
  pname = "preview";
  version = "0-unstable-2026-12-09";

  src = fetchFromGitHub {
    owner = "Urie96";
    repo = "preview-bin.yazi";
    rev = "4f1ff26fdafc9d3e0d9a0be18f45be7203f5f792";
    sha256 = "sha256-f2upaJAV6DYG7Q4cgr5sti6oNC5EoZw4wriDDLTnsUA=";
  };

  cargoRoot = "preview";
  buildAndTestSubdir = "preview";

  doCheck = false;

  cargoHash = "sha256-8m6cJwpMXY7ykkloWv2U5T95CI1yaycV8Cj2SJzC6bs=";

  postInstall = ''
    install -Dm644 $src/main.lua $out/preview-bin.yazi/main.lua
    substituteInPlace $out/preview-bin.yazi/main.lua \
      --replace-fail 'local CMD = "preview"' 'local CMD = "${placeholder "out"}/bin/preview"'
  '';

  meta.mainProgram = "preview";
}
