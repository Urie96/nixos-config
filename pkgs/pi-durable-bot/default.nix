{
  lib,
  buildNpmPackage,
  fetchFromGitHub,
  nodejs,
}:

buildNpmPackage (finalAttrs: {
  pname = "pi-durable-bot";
  version = "0-unstable-2026-12-25";

  src = fetchFromGitHub {
    owner = "Crokily";
    repo = "pi-durable-bot";
    rev = "4dfddfc9ab01a5a017b943135db30f3a3ee23d96";
    hash = "sha256-iSHSnEIsVsOPoyUuFWs1pMzLPuI6o29kdYzGw63fNFM=";
  };

  npmDepsHash = "sha256-gG/BbtW/fxzEBYehgWBSCSdx9+1dgkPCeJgHCXY1obQ=";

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
