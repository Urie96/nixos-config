{
  lib,
  buildGoModule,
  fetchFromGitHub,
  fetchPnpmDeps,
  nodejs,
  pnpm_12,
  pnpmConfigHook,
  makeWrapper,
  yt-dlp,
  ffmpeg,
  deno,
}:
/*
  单仓库两端：server/（Go module，只提供 API）和 frontend/（Vite + pnpm 静态站点）。

  两个构建合在一个 derivation 里，理由和 music-tag-web 一样：src / vendorHash /
  pnpmDeps.hash 都写在一处，nix-update 才能一次把三者一起更新。

  前端产物装到 $out/share/public，由宿主机 nginx 直接托管；后端不做静态文件服务。
  yt-dlp / ffmpeg / deno 通过 wrapper 放进 PATH：
  - yt-dlp、ffmpeg 是下载与合并格式的运行时依赖
  - deno 是 yt-dlp 解 YouTube 播放器 JS 用的默认 JS 运行时
*/
buildGoModule (finalAttrs: {
  pname = "yt-dlp-web-ui";
  # 上游没有 tag，nix-update --version=branch 会把版本写成 0-unstable-<日期>
  version = "0-unstable-2026-12-19";

  src = fetchFromGitHub {
    owner = "Urie96";
    repo = "yt-dlp-web-ui";
    rev = "12de3cfe5c89c14a81ac5d857341261ee9803f56";
    hash = "sha256-ML2vD+Mj3Vp4ciN3kAv4iV3nrLcufBvhnTztyjjkSAY=";
  };

  # Go module 在 server/ 子目录，入口是 server/cmd/yt-dlp-webui
  modRoot = "server";
  vendorHash = "sha256-9NLUNQ/xqIE7XtDNQd3eGGTGslqSA0sEMZZePNwr4qc=";

  ldflags = [
    "-X"
    "github.com/urie96/yt-dlp-web-ui/version.Version=${finalAttrs.version}"
  ];

  # 前端：pnpm workspace 在 frontend/
  # pnpmRoot 是相对于 configurePhase 里 `cd "$modRoot"` 之后的当前目录，
  # 所以这里要从 server/ 往回上一层。
  pnpmRoot = "../frontend";
  pnpmDeps = fetchPnpmDeps {
    inherit (finalAttrs) pname version src;
    pnpm = pnpm_12;
    sourceRoot = "${finalAttrs.src.name}/frontend";
    fetcherVersion = 5;
    hash = "sha256-4VAwZs7eDWOTFgWu/RWiawpuVCIGsMTX5z6tHjyFoZA=";
  };

  nativeBuildInputs = [
    nodejs
    pnpm_12
    pnpmConfigHook
    makeWrapper
  ];

  # pnpmConfigHook 在 postConfigure 里已经离线装好 node_modules
  preBuild = ''
    pushd "$pnpmRoot"
    pnpm run build
    popd
  '';

  # buildGoModule 会为 vendorHash 另起一个 go-modules derivation，它继承了
  # nativeBuildInputs（因此也带上了 pnpmConfigHook），但并不需要 node_modules，
  # 而且没有 pnpmDeps。
  overrideModAttrs = _: {
    dontPnpmConfigure = true;
    preBuild = "";
  };

  postInstall = ''
    mkdir -p $out/share
    cp -r "$pnpmRoot/dist" $out/share/public

    wrapProgram $out/bin/yt-dlp-webui \
      --prefix PATH : ${
        lib.makeBinPath [
          yt-dlp
          ffmpeg
          deno
        ]
      }
  '';

  passthru = {
    # 前端静态站点的位置（nginx 的 root）
    web = "${finalAttrs.finalPackage}/share/public";
  };

  meta = {
    description = "Web UI for yt-dlp: API-only Go backend + React static frontend";
    homepage = "https://github.com/Urie96/yt-dlp-web-ui";
    license = lib.licenses.gpl3Only;
    mainProgram = "yt-dlp-webui";
    platforms = [ "x86_64-linux" ];
  };
})
