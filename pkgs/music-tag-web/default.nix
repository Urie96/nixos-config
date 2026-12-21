{
  lib,
  rustPlatform,
  fetchFromGitHub,
  fetchPnpmDeps,
  nodejs,
  pnpm_10,
  pnpmConfigHook,
}:
/*
  Monorepo: rust/：后端（bin `mtw`），web/：Vue 3 静态站点（vite）。

  两个构建放在同一个 derivation 里，因为 updater（pkgs/updater）按目录调
  nix-update，src / cargoHash / pnpmDeps 写在一处才能一起更新。

  前端是纯静态产物，装到 $out/share/public，由宿主机 nginx 托管；
  后端不做鉴权，只监听 127.0.0.1（见上游 README 的部署一节）。
*/
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "music-tag-web";
  # 上游没有 tag/release，nix-update --version=branch 生成的版本号就是
  # 0-unstable-<commit 日期>，这里跟它保持一致（否则每次更新都会把前缀冲掉）。
  version = "0-unstable-2026-12-09";

  src = fetchFromGitHub {
    owner = "Urie96";
    repo = "music-tag-web";
    rev = "401abb03bf72983d83d68def35ba8a7d5b48ea44";
    hash = "sha256-1uJZDYG1FHycWlQfa9UAu09Liy1oDv7rPW78r9rfyAI=";
  };

  cargoRoot = "rust";
  # cargoRoot 只影响 vendor/lockfile 查找，构建和检查阶段要另外 cd 进去。
  buildAndTestSubdir = finalAttrs.cargoRoot;
  cargoHash = "sha256-f1L5hpCq3QgJijz0RaXEqkwTt1/Zj0Un6Cw1+Fus6Js=";

  # 前端：pnpm workspace 在 web/ 子目录，依赖用固定的 store 离线安装。
  pnpmRoot = "web";
  pnpmDeps = fetchPnpmDeps {
    inherit (finalAttrs) pname version src;
    pnpm = pnpm_10;
    sourceRoot = "${finalAttrs.src.name}/web";
    fetcherVersion = 5;
    hash = "sha256-J6ut2ZcZ+ZQFVbNV/bsFuN/lqpYRu6dFfeZFehVdhFU=";
  };

  nativeBuildInputs = [
    nodejs
    pnpm_10
    pnpmConfigHook
  ];

  # pnpm config hook 已经在 pnpmRoot 里装好 node_modules；cargo 的 buildPhase
  # 由 rustPlatform 接手，所以前端构建挂在 preBuild。
  preBuild = ''
    # nixpkgs 的 cargo setup hook 会强制这些 crate 用 pkg-config 找系统库；
    # 这里反过来，让 zstd-sys / libsqlite3-sys 编译 crate 自带的源码，
    # 二进制就不依赖系统的 libzstd / libsqlite3（上游 README 的“无运行时依赖”）。
    unset ZSTD_SYS_USE_PKG_CONFIG LIBSQLITE3_SYS_USE_PKG_CONFIG

    pushd "$pnpmRoot"
    pnpm run build
    popd
  '';

  # 后端二进制 + 前端静态站点，hackbook 同款布局（nginx root 指向 share/public）。
  postInstall = ''
    mkdir -p $out/share
    cp -r "$pnpmRoot/dist" $out/share/public
  '';

  passthru = {
    # 前端静态站点的位置（nginx 的 root），和 hackbook 的用法保持一致。
    web = "${finalAttrs.finalPackage}/share/public";
  };

  meta = {
    description = "Music library tag scraper/editor: Rust backend + Vue 3 frontend";
    homepage = "https://github.com/Urie96/music-tag-web";
    license = lib.licenses.gpl3Only;
    mainProgram = "mtw";
    platforms = [ "x86_64-linux" ];
  };
})
