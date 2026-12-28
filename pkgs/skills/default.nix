{
  pkgs,
  mattpocock-skills,
  ui-ux-pro-max-skill,
  anthropic-skills,
  # pkgs/ffmpeg-skill 那个 pin（名字带 -src 是为了不和下面 skills.ffmpeg-skill
  # 这个 attr 撞车）。
  ffmpeg-skill-src,
  # pkgs/diagram-design 那个 pin（同样带 -src 避免和 skills.diagram-design 撞名）。
  diagram-design-src,
  # pkgs/capdrop（relay 包，源码里带 skills/secret-input）。
  capdrop,
}:
let

  lib = pkgs.lib;

  # A skill package bundles Agent Skills (https://agentskills.io/specification)
  # in the same layout `pkgs.agent-browser` ships them:
  #
  #   $out/skills/<name>/SKILL.md
  #   $out/skills/<name>/scripts/…    (optional, symlinked to the CLI's bin)
  #   $out/skills/<name>/references/… (optional)
  #
  # `<package>/skills` is therefore a skills directory (one folder per skill),
  # so a consumer can point an agent at it without knowing the skill names.
  mkSkill =
    {
      name,
      src,
      # package whose `bin/` becomes the skill's `scripts/`, if the skill is
      # backed by a CLI
      scripts ? null,
      # 额外软链进 skill 根目录的东西：`{ 相对路径 = store 路径; }`。用于
      # skill 的脚本要 `import <module>`、但跑脚本的是 PATH 上那个 python
      # （不是 nix 提供的解释器）的情况 —— 把依赖链到 skill 根目录，`python -m
      # scripts.<x>` 时 sys.path[0] 就是根目录，于是谁跑都能 import 到。
      extraPaths ? { },
      # 追加到 skill 的 SKILL.md 末尾的文件。给「上游写死了某个特定
      # harness」的 skill 补一段与 harness 无关的能力适配说明（示例：
      # pkgs/skills/skill-creator/harness-note.md）。用 append 而不是 patch，
      # 上游改 SKILL.md 时不会冲突。
      appendSkillMd ? null,
      # 装到产物上的 meta（ci.nix 靠它判断 broken/unfree/platform）。默认空，
      # 只给需要说明来源/许可的 skill 传。
      meta ? { },
    }:
    pkgs.runCommand "skill-${name}" { inherit meta; } ''
      mkdir -p $out/skills
      cp -r ${src} $out/skills/${name}
      # The store copy is read-only, but the directory has to stay writable
      # while `scripts` is linked into it.
      chmod -R u+w $out/skills/${name}
      ${lib.optionalString (scripts != null) ''
        ln -s ${scripts}/bin $out/skills/${name}/scripts
      ''}
      ${lib.concatStrings (
        lib.mapAttrsToList (path: target: ''
          mkdir -p $(dirname $out/skills/${name}/${path})
          ln -s ${target} $out/skills/${name}/${path}
        '') extraPaths
      )}
      ${lib.optionalString (appendSkillMd != null) ''
        printf '\n' >> $out/skills/${name}/SKILL.md
        cat ${appendSkillMd} >> $out/skills/${name}/SKILL.md
      ''}
    '';

  callPackage = path: extra: pkgs.callPackage path (extra // { inherit mkSkill; });

  pycall = path: extra: pkgs.python3.pkgs.callPackage path (extra // { inherit mkSkill; });

  skills = {
    tmux = callPackage ./tmux { };
    music-assistant-cli = pycall ./music-assistant-cli { };
    context7-cli = pycall ./context7-cli { };
    # ui-ux-pro-max 是「数据 + 一个 python 检索脚本」的 skill，没有自己的 CLI
    # 可执行文件，所以不走 `scripts = <cli-pkg>` 那条路（那会用软链把整个
    # scripts/ 换成 bin/，把 search.py 弄丢）。上游 `.claude/skills/ui-ux-pro-max`
    # 本身就是标准 skill 目录（SKILL.md + data/ + scripts/ + references/），pin 已经
    # 把它原样装到 `$out/ui-ux-pro-max`，这里整目录交给 mkSkill 即可：
    # 不改 shebang、不加 wrapper，`python scripts/search.py` 用系统 PATH 上的
    # python（SKILL.md 自带 python3 / py -3 fallback）。
    ui-ux-pro-max = mkSkill {
      name = "ui-ux-pro-max";
      src = "${ui-ux-pro-max-skill}/ui-ux-pro-max";
    };
    skill-creator = callPackage ./skill-creator { inherit anthropic-skills; };
    # ffmpeg-skill：pin 里已经是「SKILL.md + scripts/ + references/ + templates/
    # + mcp/ + docs/contract.md」的完整 skill 目录，整份交给 mkSkill，不做改写。
    ffmpeg-skill = callPackage ./ffmpeg-skill { inherit ffmpeg-skill-src; };
    # diagram-design：pin 里已经是「SKILL.md + references/ + scripts/ +
    # assets/」的完整 skill 目录，整份交给 mkSkill，不做改写。
    diagram-design = callPackage ./diagram-design { inherit diagram-design-src; };
    # secret-input：通过浏览器表单把凭据送进本地 CLI（capdrop 项目自带 skill）。
    secret-input = callPackage ./secret-input { inherit capdrop; };
    # image-gen：本仓库自己维护的通用生图 skill（Seedream / MiniMax，
    # SKILL.md + 一个 python CLI），不 pin 上游，见 pkgs/skills/image-gen/default.nix。
    image-gen = callPackage ./image-gen { };
    # web-tools：本仓库自己维护，替代 rpiv-web-tools 扩展（只留 SearXNG 搜索 +
    # 读页面两件事），见 pkgs/skills/web-tools/default.nix。
    web-tools = callPackage ./web-tools { };
    # lark-cli 是「一个 CLI + 几十个平级子 skill」的形态，产物不是单个 skill
    # 目录，而是外层路由 skill + references/subskills/ 的二级结构，见该文件开头。
    lark-cli = callPackage ./lark-cli { };
  }
  # 从上游 pin 的源码树里切出各个 skill 子目录；那个 pin 由 nix-update 维护
  # （pkgs/mattpocock-skills）。
  // (
    let
      upstream = mattpocock-skills;
    in

    builtins.listToAttrs (
      builtins.map
        (
          path:
          let
            name = builtins.baseNameOf (builtins.unsafeDiscardStringContext path);
          in
          {
            inherit name;
            value = mkSkill {
              inherit name;
              src = path;
            };
          }
        )
        [
          "${upstream}/skills/productivity/handoff"
          "${upstream}/skills/productivity/teach"
          "${upstream}/skills/productivity/writing-for-agents"
          "${upstream}/skills/productivity/grilling"
        ]
    )
  );
in
# `recurseForDerivations` 让 ci.nix 真的去构建/缓存这些 skill
# （对照 pkgs/piExtensions）。
skills // { recurseForDerivations = true; }
