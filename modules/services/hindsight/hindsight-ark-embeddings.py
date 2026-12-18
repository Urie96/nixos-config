"""OpenAI 兼容的 /v1/embeddings → ark /embeddings/multimodal 转发器。"""

import json
import os
import random
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib import error, request

ARK_URL = os.environ["ARK_EMBEDDINGS_URL"]
ARK_MODEL = os.environ["ARK_EMBEDDINGS_MODEL"]
ARK_KEY = os.environ["ARK_EMBEDDINGS_API_KEY"]
# 默认 1024 维：pgvector HNSW 上限 2000，而 ark 只接受 1024/2048。
ARK_DIMENSIONS = int(os.environ.get("ARK_EMBEDDINGS_DIMENSIONS", "1024"))
PORT = int(os.environ.get("EMBEDDINGS_SHIM_PORT", "3120"))
# 全局在飞的 ark 请求上限：一个进程一个线程池，所有 HTTP 请求共用。
# （以前是在 do_POST 里建 pool，每个进来的请求一份，实际并发 =
#   这个数 × 客户端并发，等于没有上限——ark 429 就是这么来的。）
CONCURRENCY = max(1, int(os.environ.get("ARK_EMBEDDINGS_CONCURRENCY", "4")))
TIMEOUT = float(os.environ.get("ARK_EMBEDDINGS_TIMEOUT_SECONDS", "60"))
# 429 / 5xx / 连接错误：指数退避 + 抖动，自己等，不把 500 甩回
# hindsight（两边同时重试只会把限流放大）。
MAX_ATTEMPTS = max(1, int(os.environ.get("ARK_EMBEDDINGS_MAX_ATTEMPTS", "6")))
BACKOFF_BASE = float(os.environ.get("ARK_EMBEDDINGS_BACKOFF_BASE_SECONDS", "0.4"))
BACKOFF_CAP = float(os.environ.get("ARK_EMBEDDINGS_BACKOFF_CAP_SECONDS", "8"))

POOL = ThreadPoolExecutor(max_workers=CONCURRENCY, thread_name_prefix="ark")
COUNTERS = {"in_flight": 0, "peak": 0, "retries": 0}
COUNTERS_LOCK = threading.Lock()


def _retry_delay(attempt, retry_after):
    if retry_after:
        try:
            return min(float(retry_after), BACKOFF_CAP)
        except ValueError:
            pass
    delay = min(BACKOFF_BASE * (2 ** (attempt - 1)), BACKOFF_CAP)
    return delay * (0.5 + random.random())  # 抖动：同一批请求别同时回来


def embed_one(text, dimensions):
    """一条文本一次 ark 请求（多条 input 会被融合成一条向量）。"""
    payload = json.dumps(
        {
            "model": ARK_MODEL,
            "input": [{"type": "text", "text": text}],
            "dimensions": dimensions,
        }
    ).encode("utf-8")
    with COUNTERS_LOCK:
        COUNTERS["in_flight"] += 1
        COUNTERS["peak"] = max(COUNTERS["peak"], COUNTERS["in_flight"])
    try:
        attempt = 0
        while True:
            attempt += 1
            req = request.Request(
                ARK_URL,
                data=payload,
                method="POST",
                headers={
                    "Content-Type": "application/json",
                    "Authorization": "Bearer " + ARK_KEY,
                },
            )
            try:
                with request.urlopen(req, timeout=TIMEOUT) as resp:
                    body = json.load(resp)
                vector = (body.get("data") or {}).get("embedding")
                if not isinstance(vector, list):
                    raise RuntimeError(
                        "unexpected ark response: " + json.dumps(body)[:400]
                    )
                return vector
            except error.HTTPError as exc:
                detail = exc.read().decode("utf-8", "replace")[:400]
                retryable = exc.code == 429 or 500 <= exc.code < 600
                if not retryable or attempt >= MAX_ATTEMPTS:
                    raise RuntimeError("ark HTTP %s: %s" % (exc.code, detail))
                retry_after = exc.headers.get("Retry-After") if exc.headers else None
                delay = _retry_delay(attempt, retry_after)
            except (error.URLError, TimeoutError, ConnectionError) as exc:
                if attempt >= MAX_ATTEMPTS:
                    raise RuntimeError("ark unreachable: %s" % exc)
                delay = _retry_delay(attempt, None)
            with COUNTERS_LOCK:
                COUNTERS["retries"] += 1
            time.sleep(delay)
    finally:
        with COUNTERS_LOCK:
            COUNTERS["in_flight"] -= 1


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def _send(self, code, payload):
        body = json.dumps(payload).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path.rstrip("/") in ("", "/health", "/v1/health"):
            with COUNTERS_LOCK:
                snapshot = dict(COUNTERS)
            self._send(
                200,
                {
                    "status": "ok",
                    "model": ARK_MODEL,
                    "concurrency": CONCURRENCY,
                    "in_flight": snapshot["in_flight"],
                    "in_flight_peak": snapshot["peak"],
                    "retries": snapshot["retries"],
                },
            )
        else:
            self._send(404, {"error": {"message": "not found"}})

    def do_POST(self):
        if not self.path.rstrip("/").endswith("/embeddings"):
            self._send(404, {"error": {"message": "not found"}})
            return
        try:
            length = int(self.headers.get("Content-Length") or 0)
            payload = json.loads(self.rfile.read(length) or b"{}")
            inputs = payload.get("input")
            if isinstance(inputs, str):
                inputs = [inputs]
            if not isinstance(inputs, list) or not inputs:
                raise ValueError("input must be a string or a non-empty list")
            texts = []
            for item in inputs:
                if not isinstance(item, str):
                    raise ValueError("only text input is supported")
                texts.append(item)
            # hindsight 配了 EMBEDDINGS_OPENAI_DIMENSIONS 就会带上这个字段，
            # 转发给 ark；没带就用默认值。
            dimensions = payload.get("dimensions") or ARK_DIMENSIONS
            vectors = list(POOL.map(lambda text: embed_one(text, dimensions), texts))
        except Exception as exc:
            # 原样回给 hindsight：它的 openai provider 会按 5xx 重试。
            self._send(
                500, {"error": {"message": str(exc), "type": "embeddings_shim_error"}}
            )
            return
        self._send(
            200,
            {
                "object": "list",
                "model": payload.get("model") or ARK_MODEL,
                "data": [
                    {"object": "embedding", "index": i, "embedding": v}
                    for i, v in enumerate(vectors)
                ],
                "usage": {"prompt_tokens": 0, "total_tokens": 0},
            },
        )


class Server(ThreadingHTTPServer):
    # 默认 listen backlog 只有 5：并发一上来客户端直接 Connection reset。
    request_queue_size = 128
    daemon_threads = True


if __name__ == "__main__":
    Server(("127.0.0.1", PORT), Handler).serve_forever()
