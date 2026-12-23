#!/usr/bin/env python3
"""seedream — generate or edit one image through an OpenAI-shaped Images API.

POSTs `<base>/images/generations` (the shape Volcengine Ark speaks, on the
public API and on gateways that mirror it) and writes the result to a file.
Deliberately never prints image bytes: the base64 payload is 3-5 MiB and would
swamp an agent's context, so it only ever reports a path.

Configuration is environment-only, so the caller decides where the credentials
come from:

  $ARK_API_KEY   bearer token (required; --api-key overrides)
  $ARK_BASE_URL  API base (default: Volcengine Ark public API; --base-url overrides)

Exit codes: 0 ok, 1 request/IO error, 2 bad usage or missing configuration.
"""

from __future__ import annotations

import argparse
import base64
import json
import mimetypes
import os
import pathlib
import sys
import time
import urllib.error
import urllib.request

# Versioned Ark id: it is what Volcengine's own docs and catalogues use, and it
# is accepted by the public API and by gateways that mirror it. Override with
# --model or $ARK_IMAGE_MODEL for a deployment id (`ep-…`) or another version.
DEFAULT_MODEL = "doubao-seedream-5-5-261028"
DEFAULT_BASE_URL = "https://ark.cn-beijing.volces.com/api/v3"
DEFAULT_OUT_DIR = ".pi/images"
DEFAULT_TIMEOUT = 300.0

MAGIC = (
    (b"\x89PNG\r\n\x1a\n", "png", "image/png"),
    (b"\xff\xd8\xff", "jpg", "image/jpeg"),
    (b"GIF8", "gif", "image/gif"),
    (b"BM", "bmp", "image/bmp"),
    (b"II*\x00", "tif", "image/tiff"),
    (b"MM\x00*", "tif", "image/tiff"),
)
EXT_MIME = {
    "png": "image/png",
    "jpg": "image/jpeg",
    "jpeg": "image/jpeg",
    "webp": "image/webp",
    "bmp": "image/bmp",
    "tif": "image/tiff",
    "tiff": "image/tiff",
    "gif": "image/gif",
    "heic": "image/heic",
    "heif": "image/heif",
}


class Fail(Exception):
    def __init__(self, message: str, code: int = 1) -> None:
        super().__init__(message)
        self.code = code


def resolve_api_key(explicit: str | None) -> str:
    key = (explicit or os.environ.get("ARK_API_KEY") or "").strip()
    if not key:
        raise Fail("no API key: set ARK_API_KEY or pass --api-key", 2)
    return key


def resolve_base_url(explicit: str | None) -> str:
    base = (
        explicit
        or os.environ.get("ARK_BASE_URL", "").strip()
        or DEFAULT_BASE_URL
    )
    base = base.rstrip("/")
    # Accept a bare origin: "--base-url http://host:port" means ".../v1".
    if base.count("/") <= 2:
        base += "/v1"
    return base


def data_uri(path: pathlib.Path) -> str:
    try:
        raw = path.read_bytes()
    except OSError as exc:
        raise Fail(f"cannot read reference image {path}: {exc}", 2)
    ext = path.suffix.lower().lstrip(".")
    mime = EXT_MIME.get(ext) or mimetypes.guess_type(str(path))[0]
    if not mime or not mime.startswith("image/"):
        raise Fail(f"reference image {path} is not a recognised image type", 2)
    return f"data:{mime};base64,{base64.b64encode(raw).decode('ascii')}"


def sniff(data: bytes) -> tuple[str, str]:
    for magic, ext, mime in MAGIC:
        if data.startswith(magic):
            return ext, mime
    return "png", "image/png"


def unique_path(path: pathlib.Path) -> pathlib.Path:
    """Never clobber: hero.png -> hero-v2.png, hero-v3.png, ..."""
    if not path.exists():
        return path
    stem, suffix = path.stem, path.suffix
    for n in range(2, 1000):
        candidate = path.with_name(f"{stem}-v{n}{suffix}")
        if not candidate.exists():
            return candidate
    raise Fail(f"cannot find a free filename near {path}", 1)


def build_body(args: argparse.Namespace) -> dict:
    body: dict = {
        "model": args.model,
        "prompt": args.prompt,
        # Seedream stamps an "AI 生成" badge by default; opt out explicitly.
        "watermark": False,
        "response_format": "b64_json",
    }
    if args.size:
        body["size"] = args.size
    elif args.width and args.height:
        body["size"] = f"{args.width}x{args.height}"
    if args.ref:
        body["image"] = [data_uri(pathlib.Path(p).expanduser()) for p in args.ref]
    if args.seed is not None:
        body["seed"] = args.seed
    return body


def post(url: str, api_key: str, body: dict, timeout: float) -> dict:
    payload = json.dumps(body).encode("utf-8")
    request = urllib.request.Request(
        url,
        data=payload,
        method="POST",
        headers={
            "authorization": f"Bearer {api_key}",
            "content-type": "application/json",
        },
    )
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            raw = response.read()
    except urllib.error.HTTPError as exc:
        detail = exc.read().decode("utf-8", "replace")
        try:
            parsed = json.loads(detail).get("error", {})
            message = parsed.get("message") or detail
            code = parsed.get("code") or ""
        except Exception:
            message, code = detail, ""
        label = f"{code}: " if code else ""
        raise Fail(f"upstream HTTP {exc.code} — {label}{message}", 1)
    except urllib.error.URLError as exc:
        raise Fail(f"cannot reach {url}: {exc.reason}", 1)
    try:
        return json.loads(raw)
    except json.JSONDecodeError:
        raise Fail(f"upstream returned non-JSON ({len(raw)} bytes)", 1)


def fetch_url(url: str, timeout: float) -> bytes:
    try:
        with urllib.request.urlopen(url, timeout=timeout) as response:
            return response.read()
    except (urllib.error.URLError, urllib.error.HTTPError) as exc:
        raise Fail(f"cannot download generated image: {exc}", 1)


def pick_item(result: dict) -> dict:
    data = result.get("data") or []
    if not data or not isinstance(data[0], dict):
        raise Fail("upstream response has no data[] image", 1)
    return data[0]


def resolve_out(args: argparse.Namespace, ext: str) -> pathlib.Path:
    if args.out:
        out = pathlib.Path(args.out).expanduser()
        if out.is_dir():
            stamp = time.strftime("%Y%m%d-%H%M%S")
            return out / f"seedream-{stamp}.{ext}"
        return out
    base = pathlib.Path(args.out_dir or DEFAULT_OUT_DIR).expanduser()
    stamp = time.strftime("%Y%m%d-%H%M%S")
    return base / f"seedream-{stamp}.{ext}"


def run(args: argparse.Namespace) -> int:
    api_key = resolve_api_key(args.api_key)
    base = resolve_base_url(args.base_url)
    url = f"{base}/images/generations"

    if args.check:
        # Config only: no request is sent, so this works against any endpoint
        # and cannot spend quota just to answer "where would this go?".
        print(f"endpoint : {url}")
        print(f"model    : {args.model}")
        print(f"api key  : ****{api_key[-4:]} ({len(api_key)} chars)")
        return 0

    if not args.prompt and not args.prompt_file:
        raise Fail("--prompt or --prompt-file is required", 2)
    if args.prompt_file:
        args.prompt = pathlib.Path(args.prompt_file).expanduser().read_text(encoding="utf-8")

    body = build_body(args)
    item = pick_item(post(url, api_key, body, args.timeout))

    if item.get("b64_json"):
        raw = base64.b64decode(item["b64_json"])
    elif item.get("url"):
        raw = fetch_url(item["url"], args.timeout)
    else:
        raise Fail("upstream item carries neither b64_json nor url", 1)

    ext = (item.get("output_format") or "").lower() or sniff(raw)[0]
    out = unique_path(resolve_out(args, ext))
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_bytes(raw)

    result = {
        "path": str(out.resolve()),
        "bytes": len(raw),
        "model": result_model(body, item),
        "size": item.get("size") or body.get("size"),
        "usage": None,
    }
    if args.json:
        print(json.dumps(result, ensure_ascii=False))
    else:
        extra = f" · {result['size']}" if result["size"] else ""
        print(f"{result['path']} ({len(raw) // 1024} KiB{extra})")
    return 0


def result_model(body: dict, item: dict) -> str:
    return item.get("model") or body.get("model") or ""


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(
        prog="seedream",
        description="Generate or edit one image with Seedream (Volcengine Ark).",
    )
    parser.add_argument("--prompt", help="what to draw, or how to edit the references")
    parser.add_argument("--prompt-file", help="read the prompt from a file (UTF-8)")
    parser.add_argument(
        "--size",
        help='size token (1K, 1.5K, 2K) or "<w>x<h>"; the gateway rejects '
        "anything under 921600 total pixels",
    )
    parser.add_argument("--width", type=int, help="pixel width (with --height)")
    parser.add_argument("--height", type=int, help="pixel height (with --width)")
    parser.add_argument(
        "--ref",
        action="append",
        default=[],
        metavar="IMAGE",
        help="reference image for image-to-image; repeat for several",
    )
    parser.add_argument("--seed", type=int, help="sampling seed, if the model honours one")
    parser.add_argument(
        "--model",
        default=os.environ.get("ARK_IMAGE_MODEL") or DEFAULT_MODEL,
        help="model id or deployment id (default: $ARK_IMAGE_MODEL or " + DEFAULT_MODEL + ")",
    )
    parser.add_argument(
        "--base-url",
        help=f"API base (default: $ARK_BASE_URL or {DEFAULT_BASE_URL})",
    )
    parser.add_argument("--api-key", help="bearer token (default: $ARK_API_KEY)")
    parser.add_argument("--out", help="output file, or an existing directory")
    parser.add_argument("--out-dir", help=f"output directory (default: {DEFAULT_OUT_DIR})")
    parser.add_argument("--timeout", type=float, default=DEFAULT_TIMEOUT, help="seconds (default 300)")
    parser.add_argument("--json", action="store_true", help="machine-readable result")
    parser.add_argument("--check", action="store_true", help="print resolved config and stop")
    args = parser.parse_args(argv)

    try:
        return run(args)
    except Fail as exc:
        print(f"seedream: {exc}", file=sys.stderr)
        return exc.code
    except KeyboardInterrupt:
        return 130


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
