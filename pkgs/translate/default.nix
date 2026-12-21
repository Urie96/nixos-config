{
  lib,
  buildGoModule,
}:
buildGoModule {
  pname = "translate";
  version = "0.1.0";

  # 只保留构建需要的文件，别把 result/target 之类带进 store。
  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./go.mod
      ./main.go
    ];
  };

  # 纯标准库、无第三方依赖，不需要 go.sum / vendor。
  vendorHash = null;

  # 关掉 cgo，产出完全静态的单文件二进制（nixpkgs 的 go 默认 CGO_ENABLED=1）。
  env.CGO_ENABLED = 0;

  ldflags = [
    "-s"
    "-w"
  ];

  # rbw 不是打包依赖，运行时从 PATH 查找。
  meta = {
    description = "英译中/中译英命令行翻译工具（带 --ai 强制 AI 翻译）";
    mainProgram = "translate";
    platforms = lib.platforms.unix;
  };
}
