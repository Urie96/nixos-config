# web-tools 的 skill 包：用两个脚本替代 rpiv-web-tools 扩展。
#
# 功能边界有意比扩展窄：只留「用自己那台 SearXNG 搜」和「把一个 URL 读成文本」
# 两件事。扩展里的 10 个后端、`/web-tools` 交互配 key、per-call provider 覆盖
# 在这个环境里都是死重 —— 后端只有一个，key 在 clan vars 里。
#
# 两个脚本都是 python，理由不是「统一」而是各自都成立：
#   url-to-text  正文抽取靠 trafilatura（python 库），URL/host 解析用
#                ipaddress + urlsplit，字符集要按 Content-Type / <meta> 嗅探
#                —— 这三件事在 shell 里都是手写正则和括号剥离，容易漏。
#                传输层仍走 curl（见脚本开头的注释：urllib 只有 HTTP/1.1，
#                维基百科对 1.1 直接 403），路径在构建时写死。
#   searx-search 原本是 curl + jq，换成 python 后少一层 jq 方言，URL 编码、
#                JSON 解析、退出码集中在同一个文件里；它打的是自己那台
#                nginx，HTTP/1.1 就够，用标准库 urllib 不必多一个依赖。
#
# 用它的方式：`${nur.skills.web-tools}/skills/web-tools`，或者直接跑
# `scripts/searx-search …` / `scripts/url-to-text …`。
{
  lib,
  writers,
  symlinkJoin,
  python3,
  curl,
  mkSkill,
}:

let
  scripts = symlinkJoin {
    name = "web-tools-scripts";
    paths = [
      # 只有读页面需要 trafilatura；搜索用裸 python3 就够，不必把 lxml 拖进
      # 它那个闭包。
      # flakeIgnore E501：flake8 默认 79 列是老 PEP 8 的数字，这里按 100 列写。
      (writers.writePython3Bin "searx-search" {
        flakeIgnore = [ "E501" ];
      } (builtins.readFile ./scripts/searx-search.py))
      (writers.writePython3Bin "url-to-text" {
        libraries = ps: [ ps.trafilatura ];
        flakeIgnore = [ "E501" ];
      } (builtins.replaceStrings
        [ "@CURL@" ]
        [ "${curl}/bin/curl" ]
        (builtins.readFile ./scripts/url-to-text.py)))
    ];
  };
in
mkSkill {
  name = "web-tools";
  src = ./skill;
  scripts = scripts;

  meta = {
    description = "Agent skill: live web search (SearXNG) and page reading";
    # 没有上游仓库：skill 和脚本都在本仓库里维护。
    platforms = lib.platforms.all;
  };
}
