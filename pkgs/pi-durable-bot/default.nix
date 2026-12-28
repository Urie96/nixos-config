{
  lib,
  buildNpmPackage,
  fetchFromGitHub,
  nodejs,
}:

buildNpmPackage (finalAttrs: {
  pname = "pi-durable-bot";
  version = "0.9.13-unstable-2026-12-27";

  src = fetchFromGitHub {
    owner = "Crokily";
    repo = "pi-durable-bot";
    rev = "08513a622716cdbebadb2c1a598c385bc798fb44";
    hash = "sha256-bYSRXxs7TWKcbCX5feu7WQgg2fI2XPaLHmdFW8oumvU=";
  };

  npmDepsHash = "sha256-x1gP1NUgRAtJ+O8rAeCCE9sM0qO2aJNuY43cD2jowUU=";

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
