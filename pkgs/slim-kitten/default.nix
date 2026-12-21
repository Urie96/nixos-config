{
  buildGoModule,
  fetchFromGitHub,
}:
buildGoModule rec {
  pname = "slim-kitten";
  version = "0-unstable-2026-12-05";

  src = fetchFromGitHub {
    owner = "Urie96";
    repo = pname;
    rev = "22aab590dbf988b2a6ee2ccc459d0daaab7f4b64";
    sha256 = "sha256-x3yf5vhbtKE79+Vlxwbk6tD/iFbGwBEICf/yoEimEqY=";
  };

  vendorHash = null;

  ldflags = [
    "-s"
    "-w"
  ];

  meta.mainProgram = "slim-kitten";
}
