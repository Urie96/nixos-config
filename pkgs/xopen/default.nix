{
  lib,
  buildGoModule,
  fetchFromGitHub,
}:
buildGoModule {
  pname = "xopen";
  version = "0-unstable-2026-12-05";

  src = fetchFromGitHub {
    owner = "Urie96";
    repo = "xopen";
    rev = "3f86c29a04af002a734f9965a5f8431a2ed3ca2f";
    hash = "sha256-gxcj0y8EUaaHz3s5Ben10nmQ23qzVUy7JstLhMXmES8=";
  };

  # 无第三方依赖，不需要 vendorHash 与 go.sum。
  vendorHash = null;

  ldflags = [
    "-s"
    "-w"
  ];

  meta = {
    description = "按类型分派的 open/xdg-open wrapper，SSH 会话里走 kitty remote";
    mainProgram = "xopen";
    platforms = lib.platforms.unix;
  };
}
