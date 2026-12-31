# 上游 https://github.com/cathrynlavery/diagram-design 的一份 pin：只装 skill
# 真正会读的那棵子树 `skills/diagram-design/`（SKILL.md + references/ +
# scripts/ + assets/，仓库 37MB 里约 6.9MB 是 payload），不装仓库根目录的
# 维护者脚本/CI/tests、gallery 生成器，以及各 harness 的插件清单
# （.claude-plugin、.codex-plugin、.factory-plugin、.qoder-plugin —— 那些是给
# Claude Code / Codex / Factory / Qoder 的市场用的，跟 skill 本身无关）。
# 真正包成 skill 的是 pkgs/skills/diagram-design。
#
# 单独做成一个带 src 的 derivation，是因为 nix-update 的更新单元必须是这样：
# 它按 eval 出来的 `unsafeGetAttrPos "src"` 定位文件，再替换 `version` 和
# `src.hash`；updater 又只认 `packages.<system>.<pkgs 下的目录名>`
# （见 pkgs/updater/package.py），所以这个 attr 在 default.nix 里必须叫
# `diagram-design`，和 `skills.diagram-design` 那个 attr 互不冲突。
#
# 跟的是默认分支 HEAD：上游没有发 tag / release（`git ls-remote --tags` 是空
# 的），版本号只存在于各插件清单的 `version`（当前 2.6.x），所以
# nix-update-args 里是 `--version=branch`，版本长这样：
# `unstable-2026-12-16`（nix-update 下次更新时会自己重算这一行）。
#
# 运行期依赖（包内不带、由宿主提供，和 `npx` 装出来的形态一致）：
# - python3 跑 scripts/ 下的 self_check.py、verify_geometry.py、export_svg.py、
#   各 importer（纯标准库）；
# - PNG/PDF 导出额外要 playwright + chromium（export_png.py / export_pdf.py 都是
#   `from playwright.sync_api import sync_playwright`）。缺了 SKILL.md 允许把
#   「render and look」这步写进报告并跳过，不算致命；
# - 字体：生成的 SVG 用的是字体族名，宿主装了对应字体才不会掉字。
{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
}:

stdenvNoCC.mkDerivation {
  pname = "diagram-design";
  version = "2.6.286-unstable-2026-12-30";

  src = fetchFromGitHub {
    owner = "cathrynlavery";
    repo = "diagram-design";
    rev = "faa9d4fdd6a57736fa5061c33e97e0e6ce86b16f";
    hash = "sha256-uJbjjUBKjHo9NMZIXt1kq//U72viFv7FNnJl6HOFnVM=";
  };

  # 纯文件 payload：没有 configure/build 步骤。
  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    mkdir -p $out
    # 末尾的 `/.` 让 cp 装目录内容而不是目录本身，否则 skill 会多一层。
    cp -r skills/diagram-design/. $out/
    install -m644 LICENSE $out/LICENSE
    # tarball 里不会有，但 cp -r 会把本地构建残留带进来的话这里兜住
    find $out -name __pycache__ -type d -prune -exec rm -rf {} +

    runHook postInstall
  '';

  meta = {
    description = "Pinned payload of cathrynlavery/diagram-design (editorial diagram skill: SKILL.md, 54 type references, 12 Python helpers, 253 gallery examples)";
    homepage = "https://github.com/cathrynlavery/diagram-design";
    license = lib.licenses.mit;
    platforms = lib.platforms.all;
  };
}
