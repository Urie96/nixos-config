{
  lib,
  buildNpmPackage,
  fetchFromGitHub,
  nodejs,
}:

buildNpmPackage (finalAttrs: {
  pname = "pi-durable-bot";
  version = "0.9.16-unstable-2026-12-30";

  src = fetchFromGitHub {
    owner = "Crokily";
    repo = "pi-durable-bot";
    rev = "3850f6abfaf519bad430777cf03768ed176be7f5";
    hash = "sha256-bFAL3D1Ftt6jWSP+LgZhT4n+Hbp4kEFKT1Rkxq6zyBA=";
  };

  npmDepsHash = "sha256-/4OYoBuleGX8ySE9DgrN6szG1OSw3rHlinw/CQEGCUc=";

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
