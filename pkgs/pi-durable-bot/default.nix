{
  lib,
  buildNpmPackage,
  fetchFromGitHub,
  nodejs,
}:

buildNpmPackage (finalAttrs: {
  pname = "pi-durable-bot";
  version = "0.9.13-unstable-2026-12-26";

  src = fetchFromGitHub {
    owner = "Crokily";
    repo = "pi-durable-bot";
    rev = "66e262f192e5ab58523ac73a0a0ef4575fe72b6c";
    hash = "sha256-bAO6TXoj9fzqiRsl5rF82vcTAkVYMQJzsW1gD5nZLEk=";
  };

  npmDepsHash = "sha256-gSWR5Uyf0tIsWs626CXluDBlnOMIRwqEfr9aV1Jo0W4=";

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
