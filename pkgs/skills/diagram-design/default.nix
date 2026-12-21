# diagram-design 的 skill 包：把 pkgs/diagram-design 那个 pin 的 payload
# （SKILL.md + references/ + scripts/ + assets/ + LICENSE）原样装成
# `$out/skills/diagram-design`。
#
# 不做任何改写是有意的：
# - SKILL.md 全程用相对路径引用 references/、assets/、scripts/，12 个随包脚本
#   也用 `Path(__file__)` 定位自己，整份 payload 就是 skill 目录本身，少一层或
#   多一层目录都会把 references 和 assets 的路径弄丢；
# - 不加 wrapper、不动 shebang：解释器用宿主的 python3（纯标准库），
#   PNG/PDF 导出要宿主自己装 playwright + chromium，字体也由宿主环境提供
#   （见 pkgs/diagram-design 顶部）。
#
# 用它的方式：`${nur.skills.diagram-design}/skills/diagram-design`（nixos-config
# 里 programs.pi-coding-agent.skills 就是这么指过来的）。
{
  lib,
  diagram-design-src,
  mkSkill,
}:

mkSkill {
  name = "diagram-design";
  src = diagram-design-src;

  meta = {
    description = "Agent skill: editorial diagrams in your brand as self-contained HTML/SVG (54 visual types, .drawio/Mermaid/Excalidraw/PlantUML import, SVG/PNG/PDF export)";
    homepage = "https://github.com/cathrynlavery/diagram-design";
    license = lib.licenses.mit;
    platforms = lib.platforms.all;
    # 只产出 skill 文件，不往 PATH 装 python/playwright：宿主要有 python3，
    # PNG/PDF 导出还要 playwright + chromium（缺了 SKILL.md 允许跳过视觉检查）。
    # 这些属于部署选择，nixos-config 里用 environment.systemPackages 提供。
  };
}
