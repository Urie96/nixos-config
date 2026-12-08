#!/usr/bin/env python3
"""nixbot 的 GitHub App webhook 重投 watchdog。

## 为什么要这个

GitHub 不会自动重投失败的 webhook delivery：只要接收端在 10 秒内没回 2xx
（或者干脆没响应），这条 delivery 就永久失败，只能在 App 的 Advanced 页手动
点重投；GitHub 只保留 3 天的投递记录。实际踩到的例子是 2026-12-07T17:27:34Z
的 main push（delivery 770dd0ac…），nginx 侧只留下 `POST /webhooks/github 499`，
那次 push 就没有 CI 结果了。

nixbot 自己只兜住了一部分：`discovery.reconcile_once()` 在 `discovery_loop`
里**只跑一次**（启动时），而且只补「默认分支 head + open PR head」，所以

  · 运行中（没重启）失败的 delivery 永远不会被补；
  · PR 上的 comment 指令、label 变更、check_rerequested（Re-run 按钮）不覆盖；
  · 非默认分支、tag push 不覆盖。

而 nixbot 上游其实是**指望部署方补这一层**的：`webhooks.py` 在 DB 出问题时
故意返回 500，注释写的是 "Fail fast on DB outage: the GitHub App redelivers"。

## 怎么判定

每轮（systemd timer，默认 10 分钟）：

  1. 用 App 私钥签 JWT（openssl 签，和 nixbot/forge/github.py 同一套做法，
     不引入 PyJWT，私钥也不必进环境变量）；
  2. `GET /app/hook/deliveries` 翻 lookback 窗口内（默认 24h）的 delivery，
     cursor 分页，按 delivered_at 降序，翻到窗口外就停；
  3. 按 `guid` 聚合——同一个 guid 的所有 attempt 算一组（GitHub 重投会生成
     新的 delivery 记录，guid 不变、id 变大）；
  4. 只挑「组内没有任何一次 2xx」且「最新 attempt 是瞬时失败」的重投：
     无响应（无 status_code）、5xx，或 GitHub 侧的 502/504。
     4xx 一律不重投：签名不对、URL 不对、secret 不一致，重投一万次也不会变好；
  5. `POST /app/hook/deliveries/{id}/attempts`，同一 guid 每轮最多 max-attempts 次
     （默认 3），两次之间至少隔 cooldown（默认 20 分钟，比 timer 间隔长，
     避免 nixbot 还没缓过来就连着烧掉所有重投次数）。

这里有两道闸，缺一不可：

  · 本轮上限：如果在这条 guid 失败之后 nixbot 又成功接收过**别的** delivery，
    说明它已经活了，这条的本轮计数清零重来。否则 nixbot 宕机一小时就足以让所有
    事件在「服务还没起来」的阶段烧光次数，之后再也不会重投。
    但清零本身是个隐患：一条每次都 5xx 的毒 delivery（payload 真有问题）会
    「放弃 → 别的 delivery 成功 → 清零 → 再投」，永不停歇。
  · 累计上限：`total` 永不因「服务恢复」清零，默认 12 次封顶，专治上面这种毒
    delivery。到了就打一条 warning 永久放弃（状态里 `notified=permanent`，
    不会每轮重刷日志）。

至于「一次重投成功了、GitHub 界面上那条还是红的」：投递列表是 append-only 的，
红的是第一个 attempt 的记录，成功的是同一 guid 下新的一条。判定只看组内有没有
任何一次 2xx（`classify()` 的 `already-succeeded`），所以**不会**因此重复重投。

## 重投是安全的

nixbot 侧有两层保护，所以「重投一条它其实已经处理过的事件」不会造成重复构建：

  · `webhooks.DeliveryDeduper` 按 `X-GitHub-Delivery` GUID 去重，而且提交失败
    的路径会 `forget(guid)`，所以失败后的重投会被正常接受，成功过的事件则直接
    判为 duplicate；
  · `orchestrator` 的 stale 判断（`is_ancestor`）保证旧 commit 的重投不会压掉
    in-flight build。

**但「不会重复构建」不等于「没有副作用」**：重投的事件如果带 `herculesCI`，
nixbot 会把 effects 归属到这个 commit 上重跑（`builds.effects_commit_sha`），
而 deploy 类 effect 会把目标机器切成那个 commit 的配置。2026-12-08 就踩过：

  11:53  用 daily 分支部署了本 watchdog（daily 上才有），timer 立刻跑第一轮；
  11:53  重投了 12-07 那次 main push（2ff151c）的 500；
  11:54  nixbot 重跑 2ff151c 的 effects，deploy-home-server 把本机切回 **main**
         的配置 —— daily 上的 watchdog 连同这次改动被自己抹掉了。

结论：**watchdog 必须存在于默认分支**，否则它修好一次，就会用默认分支的配置
把任何只活在特性分支上的东西覆盖掉。想验证会触发部署的改动，先并进 main。

## 注意

这个脚本不能修「nixbot 太慢导致 GitHub 10 秒超时」本身——它只是失败之后的
兜底。那条 499 的根因在 nixbot 处理 webhook 的耗时上。
"""

from __future__ import annotations

import argparse
import base64
import json
import logging
import os
import subprocess
import sys
import time
import urllib.error
import urllib.request
from datetime import UTC, datetime, timedelta
from pathlib import Path

LOGGER = logging.getLogger("nixbot-webhook-redeliver")

# 文档里所有 /app/hook/* 端点都建议显式带上这个版本头。
API_VERSION = "2026-03-10"

# 状态码分带（和 GitHub 文档里 `?status=` 过滤的定义一致：200-399 成功，
# 400-599 失败）：
#   · 200-399：成功；
#   · 400-499：内容/凭据不对，重投没有意义；
#   · 500-599：瞬时失败，值得重投；
#   · 其它（0 / 缺失 / <200）：「没拿到响应」——GitHub 连不上、超时、或者对端
#     在 10 秒内断开，都落在这一档。注意 **不能** 把它当成 <400 的成功，
#     否则超时（status_code 可能是 0）会被误判为「已经成功过」而永不重投。
SUCCESS_MIN = 200
SUCCESS_MAX = 399
TRANSIENT_MIN = 500

# 3 天是 GitHub 的投递记录保留期；state 里比这更老的条目直接丢掉。
STATE_TTL = timedelta(days=3)


# ── JWT ──────────────────────────────────────────────────────────────────────


def _b64url(raw: bytes) -> str:
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode()


def app_jwt(app_id: int, private_key: Path) -> str:
    """用 App 私钥签一个 RS256 JWT。

    iat 往前挪 60 秒（容忍时钟漂移），exp 取 9 分钟（GitHub 上限 10 分钟）。
    openssl 能直接读 GitHub 生成的 PKCS#1 PEM，也读 PKCS#8。
    """
    issued_at = datetime.now(tz=UTC) - timedelta(seconds=60)
    claims = {
        "iat": int(issued_at.timestamp()),
        "exp": int((issued_at + timedelta(minutes=9)).timestamp()),
        "iss": str(app_id),
    }
    header = {"alg": "RS256", "typ": "JWT"}
    signing_input = f"{_b64url(json.dumps(header).encode())}.{_b64url(json.dumps(claims).encode())}"
    proc = subprocess.run(
        ["openssl", "dgst", "-binary", "-sha256", "-sign", str(private_key)],
        input=signing_input.encode(),
        capture_output=True,
        check=False,
    )
    if proc.returncode != 0:
        stderr = proc.stderr.decode(errors="replace").strip()
        raise SystemExit(f"failed to sign GitHub App JWT with {private_key}: {stderr}")
    return f"{signing_input}.{_b64url(proc.stdout)}"


# ── HTTP ─────────────────────────────────────────────────────────────────────


class ApiError(RuntimeError):
    pass


def _retry_after(headers, default: float = 5.0) -> float:
    """Retry-After 可能是秒数也可能是 HTTP date；只取秒数形式，封顶 60 秒。"""
    raw = headers.get("retry-after") if headers is not None else None
    try:
        return min(float(raw), 60.0) if raw is not None else default
    except ValueError:
        return default


def api_call(
    method: str,
    url: str,
    token: str,
    *,
    attempts: int = 3,
) -> tuple[int, object, bytes]:
    """返回 (status, headers, body)。

    只对「值得等一下」的错误重试：连接层的 URLError，以及 GitHub 的
    secondary rate limit（403/429 + Retry-After）。其它 4xx/5xx 直接抛。
    """
    last: Exception | None = None
    for attempt in range(1, attempts + 1):
        request = urllib.request.Request(url, method=method)
        request.add_header("Accept", "application/vnd.github+json")
        request.add_header("Authorization", f"Bearer {token}")
        request.add_header("X-GitHub-Api-Version", API_VERSION)
        try:
            with urllib.request.urlopen(request, timeout=30) as response:
                return response.status, response.headers, response.read()
        except urllib.error.HTTPError as err:
            body = err.read()
            if err.code in (403, 429) and attempt < attempts:
                delay = _retry_after(err.headers)
                LOGGER.warning("rate limited (HTTP %s), sleeping %.0fs", err.code, delay)
                time.sleep(delay)
                last = err
                continue
            raise ApiError(f"{method} {url} -> HTTP {err.code}: {body[:300]!r}") from err
        except urllib.error.URLError as err:
            if attempt < attempts:
                time.sleep(2 * attempt)
                last = err
                continue
            raise ApiError(f"{method} {url} -> {err.reason}") from err
    raise ApiError(f"{method} {url} -> gave up after {attempts} attempts: {last}")


def _next_link(headers) -> str | None:
    link = headers.get("link") if headers is not None else None
    if not link:
        return None
    for part in link.split(","):
        segments = part.split(";")
        if len(segments) < 2:
            continue
        target = segments[0].strip()
        if not (target.startswith("<") and target.endswith(">")):
            continue
        if any('rel="next"' in segment for segment in segments[1:]):
            return target[1:-1]
    return None


def _parse_ts(raw: str | None) -> datetime | None:
    if not raw:
        return None
    try:
        return datetime.fromisoformat(raw.replace("Z", "+00:00"))
    except ValueError:
        return None


def iter_deliveries(api_url: str, token: str, cutoff: datetime):
    """按 delivered_at 降序吐窗口内的 delivery，翻到窗口外立刻停。"""
    url = f"{api_url}/app/hook/deliveries?per_page=100"
    while url:
        _, headers, body = api_call("GET", url, token)
        page = json.loads(body)
        if not isinstance(page, list):
            raise ApiError(f"unexpected deliveries payload: {body[:300]!r}")
        for delivery in page:
            delivered_at = _parse_ts(delivery.get("delivered_at"))
            if delivered_at is not None and delivered_at < cutoff:
                return
            yield delivery
        url = _next_link(headers)


# ── 判定 ─────────────────────────────────────────────────────────────────────


def _status_code(delivery: dict) -> int | None:
    code = delivery.get("status_code")
    return code if isinstance(code, int) else None


def is_success(delivery: dict) -> bool:
    """文档里 status_code 是 required int，但「没响应」时实测可能是 0 或缺失，
    所以除了码段还认 status 文案（GitHub 自己的示例脚本和 ubicloud 都是按
    status == "OK" 判成功的）。"""
    code = _status_code(delivery)
    if code is not None and SUCCESS_MIN <= code <= SUCCESS_MAX:
        return True
    return (delivery.get("status") or "").strip().upper() == "OK"


def group_by_guid(deliveries) -> dict[str, list[dict]]:
    groups: dict[str, list[dict]] = {}
    for delivery in deliveries:
        guid = delivery.get("guid") or f"id-{delivery.get('id')}"
        groups.setdefault(guid, []).append(delivery)
    return groups


def classify(group: list[dict]) -> tuple[bool, str]:
    """(是否值得重投, 原因)。"""
    if any(is_success(delivery) for delivery in group):
        return False, "already-succeeded"
    latest = max(group, key=lambda delivery: delivery.get("id") or 0)
    code = _status_code(latest)
    if code is None or code == 0 or code < SUCCESS_MIN:
        return True, "no-response"
    if code >= TRANSIENT_MIN:
        return True, f"http-{code}"
    return False, f"non-transient-http-{code}"


# ── state ────────────────────────────────────────────────────────────────────


def load_state(path: Path) -> dict[str, dict]:
    try:
        state = json.loads(path.read_text())
    except FileNotFoundError:
        return {}
    except (OSError, ValueError):
        LOGGER.warning("state file %s unreadable, starting fresh", path)
        return {}
    if not isinstance(state, dict):
        return {}
    return {guid: entry for guid, entry in state.items() if isinstance(entry, dict)}


def save_state(path: Path, state: dict[str, dict]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(state, indent=1, sort_keys=True))
    os.replace(tmp, path)


def prune_state(state: dict[str, dict], now: float) -> dict[str, dict]:
    horizon = now - STATE_TTL.total_seconds()
    return {guid: entry for guid, entry in state.items() if (entry.get("last") or 0) >= horizon}


# ── main ─────────────────────────────────────────────────────────────────────


def run(args: argparse.Namespace) -> int:
    state_path = Path(args.state_file)
    token = app_jwt(args.app_id, Path(args.private_key))
    cutoff = datetime.now(tz=UTC) - timedelta(hours=args.lookback_hours)

    groups = group_by_guid(iter_deliveries(args.api_url, token, cutoff))
    now = time.time()
    state = prune_state(load_state(state_path), now)
    cooldown = args.cooldown_minutes * 60

    # 最近一次成功投递的时间：晚于某条 guid 上次重投时间，就说明 nixbot 已经恢复，
    # 那条的计数可以清零（见文件头「注意」下面的说明）。
    delivered = [
        _parse_ts(delivery.get("delivered_at"))
        for group in groups.values()
        for delivery in group
        if is_success(delivery)
    ]
    healthy_since = max((ts for ts in delivered if ts is not None), default=None)
    healthy_epoch = healthy_since.timestamp() if healthy_since is not None else 0.0

    redelivered = 0
    deferred = 0
    exhausted = 0
    ignored = 0
    changed = False

    for guid, group in sorted(
        groups.items(),
        key=lambda item: max(delivery.get("id") or 0 for delivery in item[1]),
    ):
        eligible, reason = classify(group)
        if not eligible:
            ignored += 1
            LOGGER.debug("skip %s: %s", guid, reason)
            continue

        latest = max(group, key=lambda delivery: delivery.get("id") or 0)
        entry = state.get(guid) or {"attempts": 0, "last": 0}
        event = latest.get("event")

        if entry.get("attempts") and (entry.get("last") or 0) < healthy_epoch:
            LOGGER.debug("resetting attempt counter for %s: nixbot accepted another delivery since", guid)
            entry["attempts"] = 0
            # 只清掉「本轮放弃」的提示；永久放弃是终态，必须留着，
            # 否则每恢复一次就要把那条 warning 再打一遍。
            if entry.get("notified") == "episode":
                entry.pop("notified")
            state[guid] = entry
            changed = True

        # 两道闸：total 是累计上限（不会被「服务恢复」清零，专治每次都 5xx 的
        # 毒 delivery —— 否则下面每次恢复都会再放 3 次，永远停不下来）；
        # attempts 是本轮上限。
        total = entry.get("total") or 0
        if total >= args.max_total_attempts:
            exhausted += 1
            if entry.get("notified") != "permanent":
                entry["notified"] = "permanent"
                changed = True
                LOGGER.warning(
                    "giving up permanently on %s (%s, delivery %s): %s, %d redeliveries total",
                    guid,
                    event,
                    latest.get("id"),
                    reason,
                    total,
                )
            continue

        if (entry.get("attempts") or 0) >= args.max_attempts:
            exhausted += 1
            # 只在放弃的那一刻告警一次，否则 journal 每 10 分钟刷一遍。
            if entry.get("notified") != "episode":
                entry["notified"] = "episode"
                changed = True
                LOGGER.warning(
                    "giving up on %s (%s, delivery %s) for now: %s, %d redeliveries this round",
                    guid,
                    event,
                    latest.get("id"),
                    reason,
                    entry["attempts"],
                )
            continue

        if now - (entry.get("last") or 0) < cooldown:
            deferred += 1
            LOGGER.info(
                "deferring %s (%s, delivery %s): %s, last redelivery %d min ago",
                guid,
                event,
                latest.get("id"),
                reason,
                int((now - (entry.get("last") or 0)) / 60),
            )
            continue

        if args.dry_run:
            LOGGER.info(
                "would redeliver %s (%s, delivery %s): %s", guid, event, latest.get("id"), reason
            )
            redelivered += 1
            continue

        api_call(
            "POST",
            f"{args.api_url}/app/hook/deliveries/{latest.get('id')}/attempts",
            token,
        )
        redelivered += 1
        entry["attempts"] = (entry.get("attempts") or 0) + 1
        entry["total"] = (entry.get("total") or 0) + 1
        entry["last"] = now
        entry.pop("notified", None)
        state[guid] = entry
        changed = True
        LOGGER.info(
            "redelivered %s (%s, delivery %s): %s, attempt %d/%d this round, %d total",
            guid,
            event,
            latest.get("id"),
            reason,
            entry["attempts"],
            args.max_attempts,
            entry["total"],
        )

    if changed and not args.dry_run:
        save_state(state_path, state)

    LOGGER.info(
        "sweep done: %d delivery group(s) in %dh window, %d redelivered, "
        "%d deferred, %d exhausted, %d not worth retrying",
        len(groups),
        args.lookback_hours,
        redelivered,
        deferred,
        exhausted,
        ignored,
    )
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0] if __doc__ else None)
    parser.add_argument("--api-url", default="https://api.github.com")
    parser.add_argument("--app-id", type=int, required=True)
    parser.add_argument("--private-key", required=True, help="GitHub App 私钥（PEM）路径")
    parser.add_argument("--state-file", required=True)
    parser.add_argument("--lookback-hours", type=int, default=24)
    parser.add_argument("--max-attempts", type=int, default=3)
    parser.add_argument("--max-total-attempts", type=int, default=12)
    parser.add_argument("--cooldown-minutes", type=int, default=20)
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--verbose", action="store_true")
    args = parser.parse_args(argv)

    logging.basicConfig(
        level=logging.DEBUG if args.verbose else logging.INFO,
        format="%(levelname)s %(message)s",
        stream=sys.stderr,
    )

    try:
        return run(args)
    except ApiError as err:
        # 退出码非 0 会被 telegraf 的 systemd_units 采集到，
        # 走现有的 vmalert → alertmanager → ntfy 告警链路。
        LOGGER.error("%s", err)
        return 1


if __name__ == "__main__":
    sys.exit(main())
