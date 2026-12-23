# 上游 https://github.com/anthropics/skills 的一份 pin，只装打包要用的 skill
# 子树（不装 spec/、template/、以及 skills/ 下其他几十个 skill）。
#
# 单独做成一个包，是为了让 nix-update 能更新它：更新单元必须是「一个带 src 的
# derivation」，且 `version` / `src.rev` / `src.hash` 三个字面量都写在这个文件里
# （nix-update 按 `unsafeGetAttrPos "src"` 定位文件后做字符串替换）。
#
# 跟的是默认分支 HEAD（nix-update-args 里是 `--version=branch`）。上游目前没有
# tag，所以 nix-update 拼出来的版本只有 commit 日期这段：`unstable-2026-12-04`。
# 哪天上游开始发 release，版本会自动变成 `<release>-unstable-<日期>`。
#
# 输出布局和上游一致（`$out/skills/skill-creator`），pkgs/skills 用
# `${anthropic-skills}/skills/skill-creator` 取它。payload 只有 272K，但上游
# tarball 是整棵 14M 的树，仍然整份下载、只留在 store 里这一棵子树。
#
# license 取 skill 自带的 LICENSE.txt（Apache-2.0）。注意上游根目录没有
# LICENSE，THIRD_PARTY_NOTICES.md 说明各 skill 的授权可能不同，所以以后从这个
# pin 里再切别的 skill 时要单独看那个子目录的 LICENSE。
{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
}:

stdenvNoCC.mkDerivation {
  pname = "anthropic-skills";
  version = "0-unstable-2026-12-22";

  src = fetchFromGitHub {
    owner = "anthropics";
    repo = "skills";
    rev = "719bc4d770751e89b8937629f83a2f87bcdef070";
    hash = "sha256-xpSuQcB2C81rJ4PZmTVooP7ZImtxVAbYtRzOsiNC2/I=";
  };

  dontConfigure = true;
  dontBuild = true;
  installPhase = ''
    runHook preInstall
    mkdir -p $out/skills
    cp -r skills/skill-creator $out/skills/
    runHook postInstall
  '';

  meta = {
    description = "Pinned payload of anthropics/skills (skill payloads are packaged in pkgs/skills)";
    homepage = "https://github.com/anthropics/skills";
    license = lib.licenses.asl20;
    platforms = lib.platforms.all;
  };
}
