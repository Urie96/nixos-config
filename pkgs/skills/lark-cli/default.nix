# lark-cli 自带的 agent skills。
#
# 上游 larksuite/cli 里有几十个平级的 `lark-*` skill（skills/lark-im、
# skills/lark-doc……），如果每个都用 mkSkill 摊开，skills 目录会被这些平级条目
# 铺满。这里按上游自己的聚合方式（isolated-skills/lark-suite）重建成二级结构，
# 一级目录只有 `lark-cli`：
#
#   $out/skills/lark-cli/SKILL.md                             # 外层路由 skill（唯一 SKILL.md）
#   $out/skills/lark-cli/references/subskills/<lark-*>/GUIDE.md   # 上游原子能力
#
# 关键点是子能力文件改名成 GUIDE.md（与 bytedcli 包内布局一致）：harness 一般会
# 递归查找 SKILL.md 来发现 skill，如果子能力保留原文件名，即使塞进子目录也会被
# 当成平级 skill 全部暴露出来。改名后只有外层一个 SKILL.md，子能力只能通过它的
# 路由表（`references/subskills/<name>/GUIDE.md`）进入，
# `lark-cli-skill.py` 同时会修正各子能力之间的相对链接
# （`../lark-shared/SKILL.md` → `../lark-shared/GUIDE.md`）。
#
# 外层 SKILL.md 取自上游 isolated-skills/lark-suite/SKILL.md，两个占位符
# （LARK_SUITE_KEYS / LARK_SUITE_ROUTES）由 lark-cli-skill.py 从各子能力
# frontmatter 生成；版本号跟 `lark-cli.version` 保持同步。
#
# CLI 本身用 nixpkgs 的 `lark-cli`（skill 的 metadata.requires.bins 里就是
# `lark-cli`），所以这里只跟着 nixpkgs 升级，不单独 pin 一份 src。注意这个包
# 只产出 skill 文件，不往 PATH 装 CLI —— 用 skill 的宿主环境要另外装
# `pkgs.lark-cli`。
#
# 使用方式与其它 skill 一致：`${nur.skills.lark-cli}/skills/lark-cli`。
{
  runCommand,
  lib,
  lark-cli,
  python3,
  mkSkill,
}:

let
  # 构建期只用来跑 lark-cli-skill.py（`import yaml`），不进 skill 的运行时闭包。
  python = python3.withPackages (ps: [ ps.pyyaml ]);

  # 上游源码树按「二级结构」重排后的 skill 目录（根下只有 SKILL.md +
  # references/），交给 mkSkill 安装成 $out/skills/lark-cli。
  layout = runCommand "lark-cli-skill-layout" { nativeBuildInputs = [ python ]; } ''
    mkdir -p $out/references/subskills

    # 子能力原样收进 references/subskills/，保留各自 references/、routes/、
    # scenes/、scripts/ 等子目录。
    cp -r ${lark-cli.src}/skills/. $out/references/subskills
    chmod -R u+w $out/references/subskills

    # SKILL.md -> GUIDE.md，并修正子能力之间指向 SKILL.md 的相对链接
    python3 ${./lark-cli-skill.py} flatten $out/references/subskills

    python3 ${./lark-cli-skill.py} render \
      ${lark-cli.src}/isolated-skills/lark-suite/SKILL.md \
      $out/references/subskills \
      ${lark-cli.version} \
      $out/SKILL.md
  '';
in
mkSkill {
  name = "lark-cli";
  src = layout;

  meta = {
    description = "飞书/Lark CLI skill：把 lark-cli 自带的 lark-* skills 收成一个二级结构的外层 skill";
    homepage = "https://github.com/larksuite/cli";
    # 上游 skills/ 与 isolated-skills/ 跟随仓库的 MIT；
    # 各子能力目录里若另有 LICENSE 以其为准。
    license = lib.licenses.mit;
    platforms = lib.platforms.all;
  };
}
