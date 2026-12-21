# anthropics/skills 的 skill-creator（pkgs/anthropic-skills 是它的 pin）。
#
# 上游那棵子树本身就是标准 skill 目录（SKILL.md + agents/ + assets/ +
# references/ + scripts/ + eval-viewer/），所以不传 `scripts`，整目录原样交给
# mkSkill；唯一改动是往 SKILL.md 末尾 append 一段 `harness-note.md`。
{
  runCommand,
  python3,
  mkSkill,
  anthropic-skills,
}:

let
  # pyyaml：scripts/quick_validate.py 里是 `import yaml`（其余脚本纯标准库），
  # 而跑脚本的是 PATH 上那个 python —— NixOS 上它没有 site-packages，所以不能
  # 指望用户自己装。做法是把 pyyaml 的 `yaml` 包软链进 skill 目录两处：
  #
  #   $out/skills/skill-creator/yaml         -> 给 `python -m scripts.<x>`
  #                                             （-m 时 sys.path[0] 是 cwd，
  #                                              也就是 skill 根目录）
  #   $out/skills/skill-creator/scripts/yaml -> 给 `python scripts/<x>.py`
  #                                             （直接跑时 sys.path[0] 是
  #                                              scripts/）
  #
  # 两处都链是因为没法预知选哪种调用方式。链接的是下面这个只含 `yaml/` 包目录的
  # 小推导，不是 pyyaml 本身：pyyaml 的运行时闭包会把 python3（213MB）拉进来，
  # 而这里连 glibc 都不进闭包，总共 216KiB。删掉 C 扩展（`_yaml.*.so`）还顺带
  # 避开一个真问题：它链的是 nixpkgs 那套 libpython + glibc，和 PATH 上另一个
  # 同名 ABI 的 python 混在一个进程里会段错误，而不是干净地 ImportError。
  pyyamlLib = runCommand "skill-creator-pyyaml" { } ''
    mkdir -p $out
    cp -r ${python3.pkgs.pyyaml}/${python3.sitePackages}/yaml $out/yaml
    chmod -R u+w $out/yaml
    find $out/yaml -name __pycache__ -type d -exec rm -rf {} +
    find $out/yaml -name '*.so' -delete
  '';
in
mkSkill {
  name = "skill-creator";
  src = "${anthropic-skills}/skills/skill-creator";
  extraPaths = {
    yaml = "${pyyamlLib}/yaml";
    "scripts/yaml" = "${pyyamlLib}/yaml";
  };
  # 上游把「评测/自动优化描述」这一段写死成 Claude Code（`claude -p`、
  # subagent、`.claude/commands`），别的 harness 读到这里会照着硬套。append 一段
  # 「先看自己有什么能力再决定」的说明，harness-specific 的部分不写死成某一家。
  # 用 append 而不是 patch：上游改 SKILL.md 时不会冲突，nix-update 照常跑。
  appendSkillMd = ./harness-note.md;
}
