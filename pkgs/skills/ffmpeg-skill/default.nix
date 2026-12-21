# ffmpeg-skill 的 skill 包：把 pkgs/ffmpeg-skill 那个 pin 的 payload（SKILL.md +
# scripts/ + references/ + templates/ + mcp/ + docs/contract.md + package.json）
# 原样装成 `$out/skills/ffmpeg-skill`。
#
# 不做任何改写是有意的：
# - SKILL.md 里的调用形式是 `python3 <skill-dir>/scripts/<tool>.py`，
#   `scripts/_contract.py` 用 `ROOT = HERE.parent` 定位自己的根，再读 ROOT 下的
#   package.json / SKILL.md / references/requests.md —— 少一层或多一层目录都会
#   把版本和 references 的路径弄丢，所以整个 payload 就是 skill 目录本身；
# - 不加 shell wrapper、不动 shebang：解释器用宿主的 python3（3.10+，纯标准库），
#   ffmpeg/ffprobe 由脚本从 PATH 解析（见 pkgs/ffmpeg-skill 顶部的运行期依赖说明）。
#   pi 一类 harness 是在普通 shell 里跑这条命令的，和用户在终端里跑的是同一条。
#
# 用它的方式：`${nur.skills.ffmpeg-skill}/skills/ffmpeg-skill`（pi 的 skills 选项
# 就是这么指过来的）。
{
  lib,
  ffmpeg-skill-src,
  mkSkill,
}:

mkSkill {
  name = "ffmpeg-skill";
  src = ffmpeg-skill-src;

  meta = {
    description = "Agent skill: edit video and audio with local FFmpeg (41 tools, contract-derived)";
    homepage = "https://github.com/kajisho5/ffmpeg-skill";
    license = lib.licenses.mit;
    platforms = lib.platforms.all;
    # 只产出 skill 文件，不往 PATH 装 ffmpeg/ffprobe：宿主环境要有
    # FFmpeg 6.1+（带 drawtext/subtitles/zscale）和 python3 3.10+，
    # 缺什么跑 `scripts/_contract.py doctor` 会列出来（nixos-config 里是
    # environment.systemPackages 的 ffmpeg 提供的）。
  };
}
