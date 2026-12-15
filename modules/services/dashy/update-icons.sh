#!/usr/bin/env bash
# 重新抓取 icons.json 里每个图标的上游 URL，并把 hash 更新成新的。
#
# 上游换了图（或加了新图标）之后跑一次；不跑的话构建会报 hash mismatch。
#
#   ./update-icons.sh          就地更新 icons.json
#   ./update-icons.sh --check  只检查不写文件；有 hash 过期或取不到时退出码 1
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")"

json=icons.json
check=0
[[ ${1:-} == --check ]] && check=1

if ! command -v jq >/dev/null; then
  echo "需要 jq：nix shell nixpkgs#jq" >&2
  exit 1
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp -- "$json" "$work/next.json"

stale=0
while IFS=$'\t' read -r key url; do
  printf '%-16s %s\n' "$key" "$url" >&2
  if ! fetched=$(nix store prefetch-file --json --name "$(basename -- "$url")" "$url" 2>&1); then
    printf '  取不到，保留原 hash：%s\n' "$(tail -n1 <<<"$fetched")" >&2
    stale=1
    continue
  fi
  new=$(jq -r .hash <<<"$fetched")
  old=$(jq -r --arg k "$key" '.[$k].hash' "$json")
  if [[ $new == "$old" ]]; then
    echo "  hash 未变" >&2
  elif ((check)); then
    printf '  hash 过期：%s -> %s\n' "$old" "$new" >&2
    stale=1
  else
    printf '  更新：%s -> %s\n' "$old" "$new" >&2
    jq --arg k "$key" --arg h "$new" '.[$k].hash = $h' "$work/next.json" > "$work/tmp.json"
    mv -- "$work/tmp.json" "$work/next.json"
  fi
done < <(jq -r 'to_entries[] | [.key, .value.url] | @tsv' "$json")

((check)) && exit $stale

if cmp -s -- "$json" "$work/next.json"; then
  echo "icons.json 无变化" >&2
else
  jq 'to_entries | sort_by(.key) | from_entries' "$work/next.json" > "$work/sorted.json"
  mv -- "$work/sorted.json" "$json"
  echo "icons.json 已更新" >&2
fi
exit $stale
