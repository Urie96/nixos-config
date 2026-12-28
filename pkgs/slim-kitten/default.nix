{
  buildGoModule,
  fetchFromGitHub,
}:
buildGoModule rec {
  pname = "slim-kitten";
  version = "0-unstable-2026-12-28";

  src = fetchFromGitHub {
    owner = "Urie96";
    repo = pname;
    rev = "84915d432a15d9f0715db8750961979e90440a68";
    sha256 = "sha256-5RRvHvBT2wik73wCWN7uNLq8Bt27xKGAVpyuThuYKag=";
  };

  vendorHash = null;

  ldflags = [
    "-s"
    "-w"
  ];

  meta.mainProgram = "slim-kitten";
}
