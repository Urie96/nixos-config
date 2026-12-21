#!/usr/bin/env python3
"""Build the single outer `lark-cli` skill from upstream larksuite/cli sources.

The upstream repo ships dozens of sibling skills (skills/lark-im, skills/lark-doc,
...) plus a routing-layer template (isolated-skills/lark-suite/SKILL.md) whose
two placeholders are normally filled in by Lark's internal packaging:

  <!-- LARK_SUITE_KEYS -->    -> list of sub-skill keys
  <!-- LARK_SUITE_ROUTES --> -> routing section pointing at each sub-skill

We reproduce that assembly with one extra step that mirrors the `bytedcli`
package layout: sub-skills are stored as `references/subskills/<name>/GUIDE.md`
instead of `references/<name>/SKILL.md`.

Why the rename matters: agent harnesses discover skills by recursively looking
for files named `SKILL.md`, so nesting untouched copies under `references/`
would still surface every sub-skill as a top-level skill. Only one `SKILL.md`
(the wrapper) may survive; the actual sub-skill bodies are reached through the
routing table in it, exactly like `bytedcli/references/subskills/*/GUIDE.md`.

Two subcommands:

  flatten <subskills-dir>                      rename SKILL.md -> GUIDE.md and
                                               fix up cross-references
  render <template> <skills-dir> <version> <out>
                                               write the outer SKILL.md
"""

import re
import sys
import textwrap
from pathlib import Path

import yaml

# Relative links/references that point at a sibling sub-skill (`../lark-shared/
# SKILL.md`, `../SKILL.md`, `../../lark-doc/SKILL.md`, ...).
RE_DOTDOT = re.compile(r"((?:\.\./)+(?:[A-Za-z0-9_.-]+/)?)SKILL\.md")
# Bare sub-skill paths used as link text (`lark-shared/SKILL.md`).
RE_SKILL_PATH = re.compile(r"(lark-[a-z0-9-]+/)SKILL\.md")
# In-document pointers to the current sub-skill's own body
# (`SKILL.md「...」`, `SKILL.md "..."`) become `GUIDE.md ...`.
RE_SELF_REF = re.compile(r"SKILL\.md(?=「|\s?\")")
# Bare mentions of the current sub-skill's body (`本域 SKILL.md`, `` `SKILL.md` ``).
# Not preceded by `/`, so paths into other skills (`.agents/skills/x/SKILL.md`)
# and the creation convention in lark-skill-maker are left untouched.
RE_BARE = re.compile(r"(?<![/\w.-])SKILL\.md")
# lark-skill-maker documents the on-disk layout for skills the agent creates,
# which must stay real `SKILL.md` files; only fix its links to our sub-skills.
NO_BARE_REWRITE = Path("lark-skill-maker/GUIDE.md")


def read_front_matter(path: Path) -> dict:
    text = path.read_text(encoding="utf-8")
    if not text.startswith("---"):
        return {}
    parts = text.split("---", 2)
    if len(parts) < 3:
        return {}
    data = yaml.safe_load(parts[1]) or {}
    return data if isinstance(data, dict) else {}


def one_line(value) -> str:
    return " ".join(str(value or "").split())


def collect(skills_dir: Path) -> list[dict]:
    skills = []
    for entry in sorted(skills_dir.iterdir()):
        guide_md = entry / "GUIDE.md"
        if not entry.is_dir() or not guide_md.is_file():
            continue
        meta = read_front_matter(guide_md)
        metadata = meta.get("metadata") or {}
        requires = metadata.get("requires") or {}
        skills.append(
            {
                "name": one_line(meta.get("name") or entry.name),
                "dir": entry.name,
                "version": one_line(meta.get("version")),
                "description": one_line(meta.get("description")),
                # cliHelp lives directly under metadata, not under metadata.requires
                "cli_help": one_line(metadata.get("cliHelp")),
                "requires_skills": [one_line(s) for s in (requires.get("skills") or [])],
            }
        )
    return skills


def flatten(subskills_dir: Path) -> int:
    """Rename every sub-skill body to GUIDE.md and fix its links in place."""
    renamed = 0
    for entry in sorted(subskills_dir.iterdir()):
        skill_md = entry / "SKILL.md"
        if entry.is_dir() and skill_md.is_file():
            skill_md.rename(entry / "GUIDE.md")
            renamed += 1

    if not renamed:
        print(f"no sub-skills found under {subskills_dir}", file=sys.stderr)
        return 1

    for path in subskills_dir.rglob("*.md"):
        text = path.read_text(encoding="utf-8")
        patched = RE_DOTDOT.sub(r"\1GUIDE.md", text)
        patched = RE_SKILL_PATH.sub(r"\1GUIDE.md", patched)
        patched = RE_SELF_REF.sub("GUIDE.md", patched)
        if path.relative_to(subskills_dir) != NO_BARE_REWRITE:
            patched = RE_BARE.sub("GUIDE.md", patched)
        if patched != text:
            path.write_text(patched, encoding="utf-8")

    return renamed


def render_routes(skills: list[dict], source_version: str) -> str:
    lines = [
        "> 本节由 `lark-cli` 包构建时从上游 `skills/*/SKILL.md` 的 frontmatter 自动生成，"
        f"与 lark-cli v{source_version} 同步；共 {len(skills)} 个子能力。",
        "> 选定子能力后读取 `references/subskills/<子能力>/GUIDE.md` 获取完整操作说明。",
        "",
    ]
    for skill in skills:
        entry = f"references/subskills/{skill['dir']}/GUIDE.md"
        lines.append(f"- **`{skill['name']}`** — {skill['description']}")
        detail = [f"入口 [`{entry}`]({entry})"]
        if skill["cli_help"]:
            detail.append(f"CLI `{skill['cli_help']}`")
        if skill["requires_skills"]:
            detail.append("前置 " + "、".join(f"`{s}`" for s in skill["requires_skills"]))
        lines.append("  - " + " · ".join(detail))
    return "\n".join(lines) + "\n"


def render(template_path: Path, skills_dir: Path, version: str, out_path: Path) -> int:
    skills = collect(skills_dir)
    if not skills:
        print(f"no sub-skills found under {skills_dir}", file=sys.stderr)
        return 1

    keys = "、".join(skill["name"] for skill in skills)

    text = template_path.read_text(encoding="utf-8")
    # The upstream template is written for the aggregated `lark-suite` skill; we
    # ship the same routing layer under the package name `lark-cli`.
    text = text.replace("lark-suite", "lark-cli").replace("# Lark Suite", "# Lark CLI")
    # The template addresses sub-skills as references/<name>/SKILL.md; ours live
    # one level deeper and are named GUIDE.md (bytedcli layout).
    text = text.replace("SKILL.md", "GUIDE.md")
    text = text.replace("references/", "references/subskills/")
    # Keep the wrapper's front-matter version in lockstep with the CLI it routes to.
    text = re.sub(r"(?m)^version: .*$", f"version: {version}", text, count=1)
    text = text.replace("<!-- LARK_SUITE_KEYS -->", keys)
    text = text.replace("<!-- LARK_SUITE_ROUTES -->", render_routes(skills, version))

    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(textwrap.dedent(text).lstrip() + "\n", encoding="utf-8")
    return 0


def main() -> int:
    if len(sys.argv) < 2:
        print(__doc__, file=sys.stderr)
        return 2

    mode = sys.argv[1]
    if mode == "flatten" and len(sys.argv) == 3:
        return 0 if flatten(Path(sys.argv[2])) else 1
    if mode == "render" and len(sys.argv) == 6:
        return render(
            Path(sys.argv[2]),  # template SKILL.md
            Path(sys.argv[3]),  # sub-skills dir (post-flatten)
            sys.argv[4],  # lark-cli version
            Path(sys.argv[5]),  # output SKILL.md
        )

    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main())
