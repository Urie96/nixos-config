{
  lib,
  buildNpmPackage,
  fetchFromGitHub,
  nodejs,
}:

buildNpmPackage (finalAttrs: {
  pname = "pi-durable-bot";
  version = "0-unstable-2026-12-26";

  src = fetchFromGitHub {
    owner = "Crokily";
    repo = "pi-durable-bot";
    rev = "4dbadc177cae5d9a71d4ce41e8baa96d5e38798a";
    hash = "sha256-A0xwc8fr0T3wMgXW5NpKoNOaVKbUBs9hA5O78fmqfV4=";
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
