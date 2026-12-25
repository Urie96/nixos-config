#!/usr/bin/env bash
# 按 ark-proxy 的 /v1/models 生成 pi 的 models.json（字段映射在 pi-ark-models.jq）。
#
# 同目录的 default.nix 把它包成 `pi-ark-models` 命令，并在 home-manager 激活时调用；
# 那边用环境变量把 models.json 路径、接口地址和 jq 过滤器钉成构建时的值，所以这个文件
# 自己保持普通 bash + 合理默认值，可以直接跑、也可以单独改。
#
# 为什么不走 programs.pi-coding-agent.models：那是 home.file，落到家目录的是指向
# /nix/store 的只读软链，而 ark 的 ep-* 端点会换，模型清单得在激活时按接口现算。
#
# 退出码永远是 0：home-manager 的激活脚本是 `set -eu`，任何非零退出都会把整次切换
# 打断（后面的 reloadSystemd 之类都不再跑）。所以除了每个已知失败点显式 exit 0，
# 再兜一层 ERR trap：写盘失败、接口改字段、权限不足这类没预料到的错误也只告警。

set -euo pipefail

trap 'echo "pi-ark-models: 生成失败（保留现有 models.json）" >&2; exit 0' ERR

out=${PI_ARK_MODELS_OUT:-$HOME/.pi/agent/models.json}
url=${PI_ARK_MODELS_URL:-http://127.0.0.1:18222/v1/models}
base_url=${url%/models}
filter=${PI_ARK_MODELS_JQ:-$(dirname "$(readlink -f "$0")")/pi-ark-models.jq}

# token 由 ark-proxy 缓存在这里，fish 的 shellInit 也从同一个文件读
# （modules/scene/work/default.nix）。激活脚本不走交互 shell，所以自己读一次。
token_file=$HOME/.cache/ark-proxy/token
token=
if [ -r "$token_file" ]; then
	token=$(tr -d '[:space:]' <"$token_file")
fi
if [ -z "$token" ]; then
	token=${ARK_API_KEY:-}
fi
if [ -z "$token" ]; then
	echo "pi-ark-models: 没有 token（$token_file 不可读，ARK_API_KEY 也没设），保留现有 models.json" >&2
	exit 0
fi

# fail-soft：devbox 上的 ark-proxy 是 user service，而 home-manager 的激活是开机时跑的
# system oneshot，谁先谁后不确定。拉不到就保留上一份 models.json。
if ! body=$(curl -fsS --max-time 10 -H "Authorization: Bearer $token" "$url"); then
	echo "pi-ark-models: 拉取 $url 失败（ark-proxy 没起？），保留现有 models.json" >&2
	exit 0
fi
if ! json=$(printf '%s' "$body" | jq -f "$filter" --arg baseUrl "$base_url"); then
	echo "pi-ark-models: 解析 $url 的响应失败，保留现有 models.json" >&2
	exit 0
fi
count=$(printf '%s' "$json" | jq '.providers.ark.models | length')
if [ "$count" -eq 0 ]; then
	echo "pi-ark-models: $url 里没有可用的对话模型，保留现有 models.json" >&2
	exit 0
fi

# 原子替换：$out 以前可能是 home-manager 留下的只读软链（旧配置用
# programs.pi-coding-agent.models 生成），mv 会连软链一起换掉。
mkdir -p "$(dirname "$out")"
tmp=$(mktemp "$out.XXXXXX")
cleanup() { rm -f "$tmp"; }
trap cleanup EXIT
printf '%s\n' "$json" >"$tmp"
chmod 600 "$tmp"
mv -f "$tmp" "$out"
trap - EXIT
printf 'pi-ark-models: %s 个模型 → %s\n' "$count" "$out"
