# 上游 https://github.com/mattpocock/skills 的一份 pin，只装源码（不打包任何
# skill）。真正的 skill 包在 pkgs/skills/ 里从这棵树的子目录切出来。
#
# 单独做成一个包，是为了让 nix-update 能更新它：nix-update 的更新单元必须是
# 「一个带 src 的 derivation」，且 `version` / `src.rev` / `src.hash` 三个字面量
# 都写在这个文件里（它按 eval 出来的 `unsafeGetAttrPos "src"` 定位文件，然后做
# 字符串替换）。之前用 sources.mattpocock-skills（niv/nivv 的 spec attrset）
# 就没有 outputHash/rev，nix-update 无从下手。
#
# 跟的是默认分支 HEAD（和以前 sources/config.toml 里的 `github =` 一样，那块只看
# 分支、不认 tag），所以 nix-update-args 里是 `--version=branch`。上游其实发了
# v1.3.x 的 release，但 branch 模式会把它拼成 `<最新 release>-unstable-<commit 日期>`，
# 于是版本长这样：`1.3.2-unstable-2026-12-10`。rev 和 hash 由 nix-update 一起替换，
# HEAD 一前进就自动跟上。
#
# 想改成跟 release 就把 nix-update-args 里的 `--version=branch` 删掉，并把 rev 写成
# `rev = "v${version}";`（现在跟分支，所以写的是 commit）。
{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
}:

stdenvNoCC.mkDerivation {
  pname = "mattpocock-skills";
  version = "1.3.2-unstable-2026-12-19";

  src = fetchFromGitHub {
    owner = "mattpocock";
    repo = "skills";
    rev = "6634aff3416b6cd9cc6ac825ab68349096ff35eb";
    hash = "sha256-4hKYMz0//J5qbnQK8kNRJ5Vf/4oVByDMbnRZwazRuGM=";
  };

  # 输出就是解包后的源码树，pkgs/skills 用 `${mattpocock-skills}/skills/...`
  # 取子目录。
  dontConfigure = true;
  dontBuild = true;
  installPhase = ''
    runHook preInstall
    mkdir -p $out
    cp -r . $out
    runHook postInstall
  '';

  meta = {
    description = "Pinned source of mattpocock/skills (skill payloads live in pkgs/skills)";
    homepage = "https://github.com/mattpocock/skills";
    license = lib.licenses.mit;
    platforms = lib.platforms.all;
  };
}
