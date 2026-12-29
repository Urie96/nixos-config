{
  lib,
  buildNpmPackage,
  fetchFromGitHub,
  nodejs,
}:

buildNpmPackage (finalAttrs: {
  pname = "pi-durable-bot";
  version = "0.9.16-unstable-2026-12-29";

  src = fetchFromGitHub {
    owner = "Crokily";
    repo = "pi-durable-bot";
    rev = "ff5a2944a60365e557a007398a1c07c1848cde3d";
    hash = "sha256-6l/YjcafTu2+vNBZ43HJORrFXJdncz5PbUDuu2IllGA=";
  };

  npmDepsHash = "sha256-oDq8tfRtci38fi9ktrpJZbb2i+InnCut6HpEMcMrxgI=";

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
