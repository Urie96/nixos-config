{
  lib,
  buildNpmPackage,
  fetchFromGitHub,
  nodejs,
}:

buildNpmPackage (finalAttrs: {
  pname = "pi-durable-bot";
  version = "0-unstable-2026-12-23";

  src = fetchFromGitHub {
    owner = "Urie96";
    repo = "pi-durable-bot";
    rev = "7d39ef72d95f6987a38000aa71b9897f70c0299b";
    hash = "sha256-r/sDwpt6ar+XBrQ6VmAOkxFynfAzPTdKYcTJQ5bX/cA=";
  };

  npmDepsHash = "sha256-gG/BbtW/fxzEBYehgWBSCSdx9+1dgkPCeJgHCXY1obQ=";

  # 上游要求 Node.js 24+，nixpkgs 的 nodejs 已经满足。
  inherit nodejs;

  meta = {
    description = "The open-source Grok Bot, without the app: a personal agent in your chat apps";
    homepage = "https://github.com/Urie96/pi-durable-bot";
    license = lib.licenses.mit;
    mainProgram = "pots";
    platforms = [ "x86_64-linux" ];
  };
})
