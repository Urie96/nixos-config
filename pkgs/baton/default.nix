{
  lib,
  rustPlatform,
  fetchFromGitHub,
}:
rustPlatform.buildRustPackage rec {
  pname = "baton";
  version = "0-unstable-2026-11-28";

  src = fetchFromGitHub {
    owner = "Urie96";
    repo = pname;
    rev = "6e0bb20842884f542e9645be77ccfa8490ac5599";
    sha256 = "sha256-QlCR3IDsiCpG7fK8F0u/0wkZm50hUqoUAxoo7vYxJCw=";
  };

  cargoHash = "sha256-9sB9yAoNosZ4oul4LBHg724Nmmh4yv8BbvI5ZooSy3E=";

  meta = with lib; {
    description = "Pass a command from a remote shell to allow-listed actions on the local machine";
    homepage = "https://github.com/Urie96/baton";
    license = licenses.mit;
    mainProgram = "baton";
    platforms = platforms.unix;
  };
}
