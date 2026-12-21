{
  lib,
  buildGoModule,
  fetchFromGitHub,
}:
buildGoModule {
  pname = "fmt-file";
  version = "0-unstable-2026-12-05";

  src = fetchFromGitHub {
    owner = "Urie96";
    repo = "fmt-file";
    rev = "6f8978333413bd16e10d709ff6f565b64286d429";
    hash = "sha256-e2Fy5ixNx5X9hm8BjddArlATPSDVB6G5F2ip2oZl1tA=";
  };

  # 纯标准库、无第三方依赖，不需要 go.sum / vendor。
  vendorHash = null;

  # 关掉 cgo，产出完全静态的单文件二进制（nixpkgs 的 go 默认 CGO_ENABLED=1）。
  env.CGO_ENABLED = 0;

  ldflags = [
    "-s"
    "-w"
  ];

  # 各个格式化器（nixfmt/shfmt/ruff/biome/prettierd/...）不是打包依赖，
  # 运行时从 PATH 查找。
  meta = {
    description = "统一的代码格式化入口（按语言分发到 nixfmt/shfmt/ruff/biome/prettierd 等，并支持 Markdown 内嵌代码块）";
    mainProgram = "fmt-file";
    platforms = lib.platforms.unix;
  };
}
