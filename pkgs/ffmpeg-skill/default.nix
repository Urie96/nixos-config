# 上游 https://github.com/kajisho5/ffmpeg-skill 5.x 是一份 Rust 写的 CLI：
# 从 npm 包 `ffmpeg-skill` 分发 —— `programs/<platform>.br` 是 brotli 压的
# 静态可执行文件，`bin/ffmpeg-skill.js` 只是把它解压出来再 spawn。
# 所以这里装两样东西：
#   $out/bin/ffmpeg-skill             解压出来的静态二进制（运行时只要 PATH 上有 ffmpeg）
#   $out/skills/ffmpeg-skill/SKILL.md 上游给 agent 的说明书（讲 `ffmpeg-skill edit …` 那些用法）
# skill 本体在 pkgs/skills/ffmpeg-skill（把 $out/skills/ffmpeg-skill 装成 skill）。
#
# 单独做成一个带 src 的 derivation 是给 nix-update 用的：它按 eval 出来的
# `unsafeGetAttrPos "src"` 定位文件，再替换 `version` 和 `src.hash`；updater 只认
# `packages.<system>.<pkgs 下的目录名>`（见 pkgs/updater/package.py），所以 attr 名
# 必须叫 `ffmpeg-skill`。
#
# 运行期依赖：ffmpeg / ffprobe 要在 PATH 上（由 modules/scene/pkgsets.nix 的
# ffmpeg-headless 提供）。二进制是 static-pie，没有别的共享库依赖。
{
  lib,
  stdenvNoCC,
  fetchurl,
  brotli,
}:

stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "ffmpeg-skill";
  version = "5.0.0";

  src = fetchurl {
    url = "https://registry.npmjs.org/ffmpeg-skill/-/ffmpeg-skill-${finalAttrs.version}.tgz";
    hash = "sha256-WeqLuL17Tg5NAUgGsz5FacemYJFcg8usyCN7ocWGB3w=";
  };

  nativeBuildInputs = [ brotli ];
  dontConfigure = true;
  dontBuild = true;
  dontUnpack = true;

  installPhase = ''
    runHook preInstall

    mkdir -p $out/bin $out/skills/ffmpeg-skill unpacked
    tar xzf $src -C unpacked \
      package/programs/linux-x64.br \
      package/skills/ffmpeg-skill/SKILL.md \
      package/LICENSE

    brotli -d -c unpacked/package/programs/linux-x64.br > $out/bin/ffmpeg-skill
    chmod 755 $out/bin/ffmpeg-skill

    install -m644 unpacked/package/skills/ffmpeg-skill/SKILL.md $out/skills/ffmpeg-skill/
    install -m644 unpacked/package/LICENSE $out/

    runHook postInstall
  '';

  meta = {
    description = "Pinned ffmpeg-skill 5.x CLI (static Rust binary) and its agent SKILL.md";
    homepage = "https://github.com/kajisho5/ffmpeg-skill";
    license = lib.licenses.mit;
    platforms = [ "x86_64-linux" ];
  };
})
