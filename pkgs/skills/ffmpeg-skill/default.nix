# ffmpeg-skill 的 skill 包：把 pkgs/ffmpeg-skill 那个 pin 的
# `$out/skills/ffmpeg-skill`（5.x 只有一份 12K 的 SKILL.md，讲 `ffmpeg-skill edit …`
# 这些命令用法）装成 `$out/skills/ffmpeg-skill`。
#
# 5.x 起上游从「python 脚本 + references」改成「Rust CLI + 一份 SKILL.md」：
# SKILL.md 让 agent 直接跑 `ffmpeg-skill …`（PATH 上的命令），所以这个包只管
# 说明书；CLI 本身由 pkgs/ffmpeg-skill 装到 `$out/bin/ffmpeg-skill`，并在
# modules/scene/pkgsets.nix 里和 ffmpeg-headless 一起进系统 PATH。
# （4.x 时代的 scripts/ + references/ + package.json 不再存在，别照旧路径去找。）
{
  lib,
  ffmpeg-skill-src,
  mkSkill,
}:

mkSkill {
  name = "ffmpeg-skill";
  src = "${ffmpeg-skill-src}/skills/ffmpeg-skill";

  meta = {
    description = "Agent skill: edit video and audio with local FFmpeg (ffmpeg-skill 5.x CLI)";
    homepage = "https://github.com/kajisho5/ffmpeg-skill";
    license = lib.licenses.mit;
    platforms = lib.platforms.all;
  };
}
