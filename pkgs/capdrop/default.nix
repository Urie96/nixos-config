{
  lib,
  buildGoModule,
  fetchFromGitHub,
}:
buildGoModule rec {
  pname = "capdrop";
  version = "0-unstable-2026-12-29";

  src = fetchFromGitHub {
    owner = "Urie96";
    repo = "capdrop";
    rev = "ce435efbdf7fd989cb8ff13ac26e2de00dbe116f";
    hash = "sha256-myco+ehhR4+eZ2hnwUMz2bRSCTTNeHvMRudusmaxM00=";
  };

  # Go 标准库实现，无第三方依赖，不需要 go.sum / vendor。
  vendorHash = null;

  subPackages = [ "relay" ];

  # 仓库里的目录叫 relay，二进制按项目名安装成 capdrop-relay。
  postInstall = ''
    mv $out/bin/relay $out/bin/capdrop-relay
  '';

  env.CGO_ENABLED = 0;
  ldflags = [
    "-s"
    "-w"
  ];

  # 同一份源码里的 skill 给 pkgs/skills/secret-input 打包用。
  passthru.skillDir = "${src}/skills/secret-input";

  meta = {
    description = "Self-hosted out-of-band secret relay for CLI agents (capdrop-relay)";
    homepage = "https://github.com/Urie96/capdrop";
    mainProgram = "capdrop-relay";
    platforms = lib.platforms.unix;
  };
}
