# 这份 derivation 抄的是 nivv 源码仓库自带的 default.nix，改了两处：
#
#   1. 原来是 `callPackage "${sources.nivv}/default.nix" { }`，源码由
#      sources/sources.nivv 提供（fetchzip，FOD）。现在改成直接写
#      fetchFromGitHub + rev/sha256，更新交给 nixbot 的 package-update 任务
#      （见同目录的 nix-update-args），不再走 sources-update。
#   2. `cargoLock.lockFile = ./Cargo.lock` 换成固定 `cargoHash`。
#
# 两处都是为了去掉求值期的 IFD：`builtin = false` 之后 sources.nivv 是一个
# derivation 输出，读它的 default.nix 和 Cargo.lock 都得先把 FOD 实现出来，
# `allow-import-from-derivation = false` 下直接报错。现在求值期一个字节都不从
# src 里读（cargoDeps 由 fetchCargoVendor 在构建期读 Cargo.lock 生成）。
#
# 维护：nix-update 会一起更新 rev / sha256 / cargoHash（它跑
# `nix-build … .cargoDeps.vendorStaging` 取新 hash），不用手工改。

# Runtime deps: `git` for github_tag / git sources and `nix` for
# nix-prefetch-url / nix-build. `skopeo` and `nix-prefetch-docker` (image
# sources) are deliberately not in PATH: only projects that pin container images
# need them.
#
# gitMinimal instead of git: nivv only ever runs `git ls-remote`, so the
# pythonSupport / sendEmailSupport / docs of the full git are dead weight
# (387 MiB -> 154 MiB of closure, i.e. 482 -> 257 MiB for nivv). ssh remotes
# still work as long as `ssh` is on PATH.
{
  lib,
  rustPlatform,
  makeWrapper,
  fetchFromGitHub,
  gitMinimal,
  nix,
}:

rustPlatform.buildRustPackage (finalAttrs: {
  pname = "nivv";
  version = "0-unstable-2026-12-10";

  src = fetchFromGitHub {
    owner = "Urie96";
    repo = "nivv";
    rev = "62b34b999c94f25d8fc391b99a769bcbe81e0ba5";
    sha256 = "sha256-8UPsgKaD+zqGNZw8BufYkvXVmyGOrPf8gxmowZtcgGw=";
  };

  cargoHash = "sha256-DCW75PpEE/P7NBRwEcxiXqvZFeqmGm419X/TKglDUS8=";

  # `--version` should print the name of the thing the user installed, so a
  # packager that overrides `version` only has to override `version`: finalAttrs
  # is re-evaluated on override, so this follows it.
  NIVV_VERSION = finalAttrs.version;

  nativeBuildInputs = [ makeWrapper ];

  postInstall = ''
    wrapProgram $out/bin/nivv --prefix PATH : ${lib.makeBinPath [ gitMinimal nix ]}
  '';

  meta = {
    description = "niv fork that can also track GitHub tags/releases, npm, pypi and docker sources";
    homepage = "https://github.com/Urie96/nivv";
    mainProgram = "nivv";
    platforms = lib.platforms.unix;
  };
})
