# 上游 https://github.com/nextlevelbuilder/ui-ux-pro-max-skill 的一份 pin。
#
# 只装 `.claude/skills/ui-ux-pro-max` 这一棵子树：它已经是「SKILL.md + data/ +
# scripts/ + references/」的成品 skill 目录，`scripts/search.py` 用
# `Path(__file__).parent.parent/"data"` 定位 CSV 的路径关系原样成立，所以这里
# 不做任何改写 —— 不加 shell wrapper、不动 shebang，解释器用系统 PATH 上的
# python（SKILL.md 里本来就有 python → python3 → py -3 的 fallback 说明）。
# 真正包成 skill 的是 pkgs/skills/ui-ux-pro-max。
#
# 单独做成一个包，是为了让 nix-update 能更新它：nix-update 的更新单元必须是
# 「一个带 src 的 derivation」，且 `version` / `src.rev` / `src.hash` 三个字面量
# 都写在这个文件里（它按 eval 出来的 `unsafeGetAttrPos "src"` 定位文件，然后做
# 字符串替换）。
#
# 跟的是默认分支 HEAD（nix-update-args 里是 `--version=branch`），所以版本长这样：
# `2.15.0-unstable-2026-12-10`。想改成跟 release 就删掉 nix-update-args 里的
# `--version=branch`，并把 rev 写成 `rev = "v${version}";`。
{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
}:

stdenvNoCC.mkDerivation {
  pname = "ui-ux-pro-max-skill";
  version = "2.15.0-unstable-2026-12-23";

  src = fetchFromGitHub {
    owner = "nextlevelbuilder";
    repo = "ui-ux-pro-max-skill";
    rev = "96cb393334889490f551333ebbc0257852df712e";
    hash = "sha256-u9b/kNTnRK7eDrPOkE/IUl9/aAQkdwCG39vl28YN4Uo=";
  };

  # 上游整棵树 32MB（多语言 README、gallery、cli、preview、projects），这里只
  # 保留 skill payload（约 3.9MB）。tarball 仍然整份下载，但 store 和二进制缓存
  # 里只有这个子树。
  dontConfigure = true;
  dontBuild = true;
  installPhase = ''
    runHook preInstall
    mkdir -p $out
    cp -r .claude/skills/ui-ux-pro-max $out/
    runHook postInstall
  '';

  meta = {
    description = "Pinned payload of nextlevelbuilder/ui-ux-pro-max-skill (skill data + BM25 search engine)";
    homepage = "https://github.com/nextlevelbuilder/ui-ux-pro-max-skill";
    license = lib.licenses.mit;
    platforms = lib.platforms.all;
  };
}
