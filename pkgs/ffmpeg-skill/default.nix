# 上游 https://github.com/kajisho5/ffmpeg-skill 5.x 是 Rust 写的 CLI（crates.io 依赖，
# 无 git 依赖），从源码编译。装两样东西：
#   $out/bin/ffmpeg-skill             编译出来的二进制（运行时只要 PATH 上有 ffmpeg）
#   $out/skills/ffmpeg-skill/SKILL.md 上游给 agent 的说明书（讲 `ffmpeg-skill edit …` 那些用法）
# skill 本体在 pkgs/skills/ffmpeg-skill（把 $out/skills/ffmpeg-skill 装成 skill）。
#
# 单独做成一个带 src 的 derivation 是给 nix-update 用的：它按 eval 出来的
# `unsafeGetAttrPos "src"` 定位文件，再替换 `version` 和 `src.hash`；updater 只认
# `packages.<system>.<pkgs 下的目录名>`（见 pkgs/updater/package.py），所以 attr 名
# 必须叫 `ffmpeg-skill`。
#
# 运行期依赖：ffmpeg / ffprobe 要在 PATH 上（由 modules/scene/pkgsets.nix 的
# ffmpeg-headless 提供）。
{
  lib,
  rustPlatform,
  fetchFromGitHub,
}:

rustPlatform.buildRustPackage (finalAttrs: {
  pname = "ffmpeg-skill";
  version = "5.0.0";

  src = fetchFromGitHub {
    owner = "kajisho5";
    repo = "ffmpeg-skill";
    tag = "v${finalAttrs.version}";
    hash = "sha256-kL07wGptEAuX7LWjUX5sMujcxUCnTGc/yIG7A1jrs4s=";
  };

  # Cargo.lock 在仓库根；cargoHash 由 nix 在首次构建时从 lock 算出来
  cargoHash = "sha256-iplXFpHXz/dGiz6xu0H8uW8Fcdo7JEUh1f3IsZzeLN4=";

  # 上游的测试要真的 ffmpeg 与样例素材，CI 里不跑（nixpkgs 也没这个包）
  doCheck = false;

  postInstall = ''
    mkdir -p $out/skills/ffmpeg-skill
    install -m644 skills/ffmpeg-skill/SKILL.md $out/skills/ffmpeg-skill/
    install -m644 LICENSE $out/
  '';

  meta = {
    description = "Pinned ffmpeg-skill 5.x CLI (Rust, built from source) and its agent SKILL.md";
    homepage = "https://github.com/kajisho5/ffmpeg-skill";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    mainProgram = "ffmpeg-skill";
  };
})
