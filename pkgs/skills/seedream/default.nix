# seedream 的 skill 包：SKILL.md + 一个 CLI（scripts/ 指向它的 bin/）。
#
# CLI 只认环境变量，不关心凭证和端点从哪来：
#   $ARK_API_KEY  bearer token（--api-key 覆盖）
#   $ARK_BASE_URL API base（--base-url 覆盖，默认官方 Ark 公网 API）
# 所以同一个 skill 既能打官方 Ark，也能指向任何镜像 Ark 协议的网关 —— 由调用
# 环境的 env 决定，脚本和 SKILL.md 都不需要知道是哪一种。
#
# 为什么是 python 而不是 shell（对比同目录的 tmux skill）：要处理 base64 的响应
# 和参考图编码 —— base64 既不能进 params（3-5 MiB 直接 E2BIG），也不该进
# transcript。python 标准库够用，宿主只要有 python3（nixos-config 已经装了）。
#
# 用它的方式：`${nur.skills.seedream}/skills/seedream`（pi 的 skills 选项就是
# 这么指过来的），或者直接跑 `scripts/seedream --check`。
{
  lib,
  writers,
  symlinkJoin,
  mkSkill,
}:

let
  scripts = symlinkJoin {
    name = "seedream-scripts";
    paths = [
      # doCheck 关掉：那个 check 是 build 期的 flake8（上游 writers 的默认行为），
      # 脚本在 CI 里不跑 lint，没必要把 flake8 拖进闭包。
      (writers.writePython3Bin "seedream" { doCheck = false; } (
        builtins.readFile ./scripts/seedream.py
      ))
    ];
  };
in
mkSkill {
  name = "seedream";
  src = ./skill;
  scripts = scripts;

  meta = {
    description = "Agent skill: generate/edit bitmaps with Seedream (Volcengine Ark)";
    # 没有上游仓库：这份 skill 和脚本都在本仓库里维护。
    platforms = lib.platforms.all;
  };
}
