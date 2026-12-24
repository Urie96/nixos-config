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
    rev = "281c10d2458825ebf56e600545f21c6ad44de9b1";
    hash = "sha256-jYPdLS54SZ8+ovFKJDvLcXB2mpud+wNNmvW+AfhgLMs=";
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
