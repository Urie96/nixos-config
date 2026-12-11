#!/usr/bin/env bash
# shellcheck shell=bash
#
# adb-tools —— 用 adb / ssh 操作那台 Android 手机的小工具集。
#
# 错误处理约定（改这个文件时请保持）：
#   1. 不许静默失败。任何非零退出都要先在 stderr 上说清「什么失败了、为什么、怎么办」。
#      Tinycast 的 "Copy From Termux" / "Paste To Termux" 会把这些输出直接展示给用户，
#      一个没有输出的 `exit 7` 对用户等于什么都没发生（这条约定就是这么来的）。
#   2. 退出码分层：2 = 用法/参数错误；3 = 环境不满足（没有设备、连不上、没有 token、
#      缺命令）；能透传的外部退出码（ssh 的远端状态、curl 的 7/28 …）就透传，别一律 1。
#   3. 先给外部工具自己的错误信息，再补一句人话和下一步提示。
#
# 调试：ADB_TOOLS_TRACE=1 会打开 ERR trap，打印出错的行号和命令。

set -o errexit
set -o nounset
set -o pipefail

readonly PROG=${PROG:-adb-tools}

# 退出码
readonly EX_USAGE=2
readonly EX_UNAVAILABLE=3

# 目标设备与服务，都可以用环境变量覆盖
readonly DEVICE_HOST=${ADB_TOOLS_HOST:-termux.lan}
readonly SSH_USER=${ADB_TOOLS_SSH_USER:-nix-on-droid}
readonly SSH_PORT=${ADB_TOOLS_SSH_PORT:-8022}
readonly SSH_FORWARD_PORT=${ADB_TOOLS_SSH_FORWARD_PORT:-8022}
readonly SHELLBOX_URL=${SHELLBOX_URL:-http://${DEVICE_HOST}:16888}
readonly CLIPBOARD_URL=${SHELLBOX_URL}/clipboard

#
# 基础设施
#

# err <消息> [补充说明...]：第一行是结论，其余每行缩进两格，方便在终端里扫。
err() {
  local line
  printf '%s: %s\n' "$PROG" "${1-}" >&2
  shift || true
  for line in "$@"; do printf '  %s\n' "$line" >&2; done
}

# die [退出码] <消息> [补充说明...]
die() {
  local code=1
  if [[ ${1-} =~ ^[0-9]+$ ]]; then
    code=$1
    shift
  fi
  err "$@"
  exit "$code"
}

# 缺外部命令时不要留给用户一句 "command not found" + 127
need() {
  local cmd
  for cmd in "$@"; do
    command -v "$cmd" >/dev/null 2>&1 ||
      die "$EX_UNAVAILABLE" "required command not found: $cmd" \
        "（用 nix 包跑时不该发生，说明 runtimeInputs 少了东西）"
  done
}

# 清理钩子：只装一个 EXIT trap，各命令把自己需要收尾的函数名注册进来
# （各自装 trap 会互相覆盖，而 EXIT trap 在函数返回后看不到函数的 local）。
CLEANUP_HOOKS=''
SHOT_TMP=''
add_cleanup() { CLEANUP_HOOKS=${CLEANUP_HOOKS:+$CLEANUP_HOOKS }$1; }
run_cleanup_hooks() {
  local hook
  for hook in $CLEANUP_HOOKS; do "$hook" >/dev/null 2>&1 || true; done
}
trap run_cleanup_hooks EXIT

if [[ -n ${ADB_TOOLS_TRACE:-} ]]; then
  trap 'rc=$?; err "abort $rc at line $LINENO: $BASH_COMMAND"' ERR
fi

#
# adb：设备选择
#

adb_list_devices() {
  local out
  if ! out=$(command adb devices -l 2>&1); then
    die "$EX_UNAVAILABLE" "'adb devices -l' failed:"$'\n'"$out"
  fi
  printf '%s\n' "$out"
}

# 输出要用的 serial；不设 ANDROID_SERIAL 时按设备数量自动决定。
adb_pick_serial() {
  need adb
  local out line
  local -a ready=() notready=()

  out=$(adb_list_devices) || exit $?
  # 不用 mapfile/read -N 之类 bash 4+ 专有写法：这个文件在某些机器上会被系统的
  # bash 3.2 直接跑一遍，别让它在那种地方莫名其妙地挂掉。
  while IFS= read -r line; do
    ready+=("$line")
  done < <(awk 'NR > 1 && $2 == "device" { print $1 }' <<<"$out")
  while IFS= read -r line; do
    notready+=("$line")
  done < <(awk 'NR > 1 && NF > 1 && $2 != "device" { printf "%s (%s)\n", $1, $2 }' <<<"$out")

  if ((${#ready[@]} == 0)); then
    if ((${#notready[@]} > 0)); then
      die "$EX_UNAVAILABLE" "no usable adb device: ${notready[*]}" \
        "hint: 重插 USB，并在手机上确认「允许 USB 调试」"
    fi
    die "$EX_UNAVAILABLE" "no adb device connected" \
      "hint: 插上手机，用 'adb devices -l' 确认能看到它"
  fi

  if ((${#ready[@]} == 1)); then
    printf '%s\n' "${ready[0]}"
    return 0
  fi

  # 多台设备时才需要交互；没有 TTY（比如被 Tinycast 调用）就直接说清楚，
  # 不要卡在 fzf 上等输入。
  if [[ ! -t 0 ]] || [[ ! -t 2 ]]; then
    die "$EX_USAGE" "multiple adb devices connected (${ready[*]}); set ANDROID_SERIAL to choose one"
  fi

  need fzf
  local picked=''
  picked=$(printf '%s\n' "${ready[@]}" | fzf --bind one:accept --prompt 'adb device> ') || true
  [[ -n $picked ]] || die "$EX_USAGE" "no device selected"
  printf '%s\n' "$picked"
}

adb() {
  if [[ -z ${ANDROID_SERIAL:-} ]]; then
    # 注意两件事：
    #   * 不能 `local`，否则 export 出了函数就消失，每次调用都要重选一遍设备；
    #   * 必须显式 `|| exit`：调用点常常在 `if !` / `||` 这种把 errexit 关掉的上下文里
    #     （例如 `if ! adb forward ...`），光靠 errexit 会出现「已经报错但接着往下跑」。
    ANDROID_SERIAL=$(adb_pick_serial) || exit $?
    export ANDROID_SERIAL
  fi
  command adb "$@"
}

#
# termux / ssh
#

adb-shell-termux() {
  local cmd rc=0
  cmd=$(
    cat <<'EOF'
export PATH=/data/data/com.termux/files/usr/bin:$PATH
export LD_PRELOAD=/data/data/com.termux/files/usr/lib/libtermux-exec-ld-preload.so
export LOGDIR=/data/data/com.termux/files/usr/var/log
export PREFIX=/data/data/com.termux/files/usr
export SVDIR=/data/data/com.termux/files/usr/var/service
export TMPDIR=/data/data/com.termux/files/usr/tmp

export TERMUX_VERSION=0.118.1
export TERMUX_MAIN_PACKAGE_FORMAT=debian

export HOME=/data/data/com.termux/files/home
export SHELL=/data/data/com.termux/files/usr/bin/fish

cd $HOME
$SHELL -l -i
EOF
  )

  adb shell -t exec run-as com.termux sh -c "$(printf "%q" "$cmd")" || rc=$?
  if ((rc != 0)); then
    err "termux shell exited with $rc" \
      "hint: 设备上有装 Termux 吗？'adb shell run-as com.termux true' 可以用来自检"
  fi
  return "$rc"
}

# ssh_run <host> [ssh args...]
# ssh 自己的错误一律是 255；其余退出码是远端命令的，原样透传。
ssh_run() {
  need ssh
  local host=$1 rc=0
  shift
  ssh \
    -p "$SSH_PORT" \
    -o ConnectTimeout=5 \
    -o ServerAliveInterval=15 \
    -o ServerAliveCountMax=3 \
    "$SSH_USER@$host" "$@" || rc=$?
  if ((rc == 255)); then
    err "ssh to $SSH_USER@$host:$SSH_PORT failed (ssh exit 255, 原因见上面的 ssh 输出)"
    return "$EX_UNAVAILABLE"
  fi
  return "$rc"
}

ssh-over-adb() {
  local rc=0
  adb forward "tcp:$SSH_FORWARD_PORT" "tcp:$SSH_FORWARD_PORT" >/dev/null || rc=$?
  if ((rc != 0)); then
    die "$EX_UNAVAILABLE" "'adb forward tcp:$SSH_FORWARD_PORT tcp:$SSH_FORWARD_PORT' failed (exit $rc)" \
      "hint: 设备是否已连接并授权？用 'adb devices -l' 看一下"
  fi

  # ssh 正常结束、失败、或者被 Ctrl-C 都要把 forward 撤掉，否则下次会抢端口。
  add_cleanup remove_forward

  ssh_run 127.0.0.1 "$@"
}

remove_forward() {
  adb forward --remove "tcp:$SSH_FORWARD_PORT" >/dev/null 2>&1 || true
}

ssh-directly() {
  ssh_run "$DEVICE_HOST" "$@"
}

# 需要在「能直连」和「只能走 adb」之间切换时，只改这一个函数。
try-ssh() {
  ssh-directly "$@"
}

#
# shellbox（手机上跑的剪贴板 HTTP 服务）
#

shellbox_token() {
  need rbw
  local token
  # rbw 的失败信息也要收进来，空 token 只会换来一个莫名的 401。
  if ! token=$(rbw get shellbox_token 2>&1); then
    die "$EX_UNAVAILABLE" "could not read 'shellbox_token' from rbw:"$'\n'"$token" \
      "hint: 如果 agent 锁着，先 'rbw unlock'"
  fi
  token=${token%%$'\n'*}
  [[ -n $token ]] || die "$EX_UNAVAILABLE" "rbw returned an empty 'shellbox_token'"
  printf '%s' "$token"
}

# shellbox_request <curl args...>：统一处理 token、超时、HTTP 错误码和网络错误。
shellbox_request() {
  need curl jq
  local token body rc=0
  token=$(shellbox_token) || exit $?

  body=$(curl -sS --fail-with-body \
    --connect-timeout 5 --max-time 20 \
    --header "Authorization: Bearer $token" \
    "$@" "$CLIPBOARD_URL") || rc=$?

  if ((rc != 0)); then
    case $rc in
      6) die "$EX_UNAVAILABLE" "cannot resolve '${DEVICE_HOST}' (curl 6)" ;;
      7)
        die "$EX_UNAVAILABLE" "cannot reach shellbox at $CLIPBOARD_URL (curl 7: 连接不上)" \
          "hint: 手机是否在同一网络且已唤醒？可以用 'adb-tools ssh-directly true' 交叉验证"
        ;;
      28) die "$EX_UNAVAILABLE" "shellbox at $CLIPBOARD_URL timed out (curl 28)" ;;
      22)
        die "$EX_UNAVAILABLE" "shellbox rejected the request (HTTP ≥ 400): ${body:-<empty body>}" \
          "hint: shellbox_token 与服务端的 token 是否一致？"
        ;;
      *) die "$rc" "curl failed with exit $rc talking to $CLIPBOARD_URL${body:+: $body}" ;;
    esac
  fi

  printf '%s' "$body"
}

clipboard-get() {
  local body
  body=$(shellbox_request --request GET) || exit $?
  [[ -n $body ]] || die "$EX_UNAVAILABLE" "shellbox returned an empty response body"
  # 先确认形状再输出：不然 {"text": null} 会先往 stdout 打个 null 再报错。
  printf '%s' "$body" | jq -e 'has("text") and (.text | type == "string")' >/dev/null 2>&1 ||
    die "$EX_UNAVAILABLE" "shellbox returned unexpected JSON: $body"
  printf '%s' "$body" | jq -r '.text'
}

clipboard-set() {
  local text payload
  if (($# > 0)); then
    text=$*
  elif [[ -t 0 ]]; then
    die "$EX_USAGE" "nothing to set: 没有参数，stdin 又是终端" \
      "usage: $PROG clipboard-set <text>   |   printf %s \"\$text\" | $PROG clipboard-set"
  else
    # 命令替换本身就会去掉结尾换行，`echo foo |` 也不会把换行带进剪贴板。
    text=$(cat) || die "$EX_UNAVAILABLE" "could not read the text from stdin"
  fi

  payload=$(jq -n --arg text "$text" '{text: $text}') ||
    die "$EX_UNAVAILABLE" "could not encode the request body with jq"
  shellbox_request --request PUT \
    --header 'Content-Type: application/json' \
    --data "$payload" >/dev/null
}

#
# screenshot
#

screenshot() {
  if [[ -t 1 ]]; then
    die "$EX_USAGE" "stdout 是终端，拒绝把 PNG 二进制打到屏幕上" \
      "usage: $PROG screenshot > screenshot.png"
  fi

  # 先落到临时文件再整体吐出：screencap/ssh 中途失败时，重定向出去的文件
  # 要么是完整 PNG 要么是空的，不会是一个截断的图。
  need mktemp head cat tr
  SHOT_TMP=$(mktemp "${TMPDIR:-/tmp}/adb-tools-shot.XXXXXX") ||
    die "$EX_UNAVAILABLE" "mktemp failed in ${TMPDIR:-/tmp}"
  add_cleanup remove_shot_tmp

  local rc=0 magic
  try-ssh "sudo /system/bin/screencap -p" >"$SHOT_TMP" || rc=$?
  if ((rc != 0)); then
    # 走不通 ssh 的时候 ssh_run 已经报过了，只有远端命令自己失败才需要补一句。
    ((rc == EX_UNAVAILABLE)) || err "screencap over ssh exited with $rc"
    return "$rc"
  fi
  if [[ ! -s $SHOT_TMP ]]; then
    die "$EX_UNAVAILABLE" "screencap produced no data (0 bytes)"
  fi

  # 用 head -c 4 按字节取魔数：`read -n 4` 在 UTF-8 locale 下是按字符数的，
  # \x89 那种非法字节会被数歪。
  magic=$(head -c 4 "$SHOT_TMP") || magic=''
  if [[ $magic != $'\x89PNG' ]]; then
    die "$EX_UNAVAILABLE" "device did not return a PNG:" \
      "$(tr -d '\000' <"$SHOT_TMP" | head -n 3)"
  fi

  cat "$SHOT_TMP"
}

remove_shot_tmp() {
  [[ -n ${SHOT_TMP:-} ]] && rm -f "$SHOT_TMP"
  return 0
}

#
# 入口
#

usage() {
  cat <<EOF
Usage: $PROG <command> [args...]

Commands:
  shell-termux                 Open an adb shell in Termux environment
  ssh-over-adb [args...]       Forward adb tcp:${SSH_FORWARD_PORT} and ssh to localhost
  ssh-directly [args...]       SSH directly to ${SSH_USER}@${DEVICE_HOST}:${SSH_PORT}
  clipboard-get                Print Android clipboard
  clipboard-set [text]         Set Android clipboard (text 省略时读 stdin)
  screenshot                   Write Android screenshot binary data to stdout
  help                         Show this help

Env:
  ANDROID_SERIAL               Pick the adb device (otherwise auto-detect)
  ADB_TOOLS_HOST               Device hostname (default: ${DEVICE_HOST})
  ADB_TOOLS_SSH_USER           ssh user (default: ${SSH_USER})
  ADB_TOOLS_SSH_PORT           ssh port (default: ${SSH_PORT})
  SHELLBOX_URL                 shellbox base URL (default: ${SHELLBOX_URL})
  ADB_TOOLS_TRACE              1 = print the failing command and line

Exit codes: 0 ok, 2 usage, 3 environment (no device / unreachable / no token),
            otherwise the exit status of the failing external command.
EOF
}

main() {
  if (($# == 0)); then
    usage >&2
    exit "$EX_USAGE"
  fi

  local cmd=$1
  shift

  case "$cmd" in
  shell-termux | termux-shell)
    adb-shell-termux "$@"
    ;;
  ssh-over-adb)
    ssh-over-adb "$@"
    ;;
  ssh-directly)
    ssh-directly "$@"
    ;;
  clipboard-get | get)
    clipboard-get "$@"
    ;;
  clipboard-set | set)
    clipboard-set "$@"
    ;;
  screenshot)
    screenshot "$@"
    ;;
  help | -h | --help)
    usage
    ;;
  *)
    err "unknown command: $cmd"
    usage >&2
    exit "$EX_USAGE"
    ;;
  esac
}

main "$@"
