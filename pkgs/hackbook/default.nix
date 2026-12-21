{
  rustPlatform,
  sqlite,
  fetchFromGitHub,
  # Frontend bundle, updated independently (see ../hackbook-web).
  web,
}:

rustPlatform.buildRustPackage rec {
  pname = "hackbook-server";
  version = "0.1.0-unstable-2026-03-18";
  src = fetchFromGitHub {
    owner = "Urie96";
    repo = "hackbook-rust";
    rev = "623e120d0ad1533a634e0e3f7247071642c8eb4a";
    sha256 = "sha256-z12pkg+KphcsGdQ3pyyJexnSzrzNxErYxz5EFbJ9aJM=";
  };
  cargoHash = "sha256-n48Zo+rjgf6GSF1RYC7nrDVAq8rNE+cKkbN09CeyiQI=";

  buildInputs = [ sqlite ];

  # Exposed to the builder as `$web` (derivation attributes become env vars).
  inherit web;

  postInstall = ''
    mkdir -p $out/share
    cp -r $web $out/share/public
  '';

  passthru = {
    inherit web;
  };

  meta = {
    mainProgram = "hackbook-server";
    platforms = [ "x86_64-linux" ];
  };
}
