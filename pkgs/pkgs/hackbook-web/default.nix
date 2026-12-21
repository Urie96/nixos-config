{
  buildNpmPackage,
  fetchFromGitHub,
}:

buildNpmPackage {
  pname = "hackbook-web";
  version = "0.1.0-unstable-2025-03-04";
  src = fetchFromGitHub {
    owner = "Urie96";
    repo = "hackbook-web";
    rev = "c8c15dfa279af5d372aa4b88b12e48abf1db65fd";
    sha256 = "sha256-AiHmAVLe3H/GQp83sxi/RrOlJrs3O4pei8VsfOqEF8g=";
  };
  npmDepsHash = "sha256-PqIC3wWAgZQXXncPjn20mxCvuANChNnP7CcTDPC7E28=";
  dontNpmInstall = true;
  installPhase = ''
    mv ./dist $out
  '';

  meta = {
    platforms = [ "x86_64-linux" ];
  };
}
