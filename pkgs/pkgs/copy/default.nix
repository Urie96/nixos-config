{
  lib,
  buildGoModule,
}:
buildGoModule {
  pname = "copy";
  version = "0.2.0";

  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./go.mod
      ./main.go
    ];
  };

  # 纯标准库,无第三方依赖,不需要 go.sum / vendor。
  vendorHash = null;

  # 关闭 cgo,产出静态单文件二进制。
  env.CGO_ENABLED = 0;

  ldflags = [
    "-s"
    "-w"
  ];

  meta = {
    description = "把 stdin 的内容复制到剪切板（SSH 下走 OSC 52，本地调用 pbcopy/wl-copy/xclip/xsel）";
    mainProgram = "copy";
    platforms = lib.platforms.unix;
  };
}
