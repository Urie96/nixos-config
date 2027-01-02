{
  lib,
  buildNpmPackage,
  fetchFromGitHub,
  nodejs,
}:

buildNpmPackage (finalAttrs: {
  pname = "pi-durable-bot";
  version = "0.9.17-unstable-2027-01-01";

  src = fetchFromGitHub {
    owner = "Crokily";
    repo = "pi-durable-bot";
    rev = "6e7f53b15cdc61de8b1cf09e51d1059a79ab5c70";
    hash = "sha256-cGAsmBLZz/mTO+wOfA20S3f7/rI4l0jIZwh3Ni8IwkM=";
  };

  # npmDepsHash 需要随 package-lock 更新（nixbot 的 bump 不会自动改）。
  npmDepsHash = "sha256-Vv7nVF4uhEGmZ5fRF2vXn+FBTO74ddPX05R12geLSOc=";

  # 上游要求 Node.js 24+，nixpkgs 的 nodejs 已经满足。
  inherit nodejs;

  meta = {
    description = "The open-source Grok Bot, without the app: a personal agent in your chat apps";
    homepage = "https://github.com/Crokily/pi-durable-bot";
    license = lib.licenses.mit;
    mainProgram = "pots";
    platforms = [ "x86_64-linux" ];
  };
})
