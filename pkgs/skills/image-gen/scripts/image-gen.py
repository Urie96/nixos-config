#!/usr/bin/env python3
"""image-gen — generate or edit one image through Seedream or MiniMax.

Providers:
  seedream  Volcengine Ark Images API (OpenAI-shaped)
  minimax   MiniMax H3-Image API (/images/generations and /images/edits)

Configuration is environment-only, so the caller decides where the credentials
come from. CLI flags override the env for one invocation:

  $IMAGE_GEN_PROVIDER  seedream | minimax (default: seedream)
  $IMAGE_GEN_BASE_URL  API base (default: the provider's public API)
  $IMAGE_GEN_API_KEY   bearer token (fallback: $ARK_API_KEY for seedream,
                       $MINIMAX_CN_API_KEY for minimax)
  $IMAGE_GEN_MODEL     model id (default: the provider's default model)

The script writes the image to disk and prints only its path: base64 payloads
are 3-5 MiB and would swamp an agent's context.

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
import tempfile
import time
import urllib.error
import urllib.request

PROVIDERS = {
    "seedream": {
        "default_base_url": "https://ark.cn-beijing.volces.com/api/v3",
        "default_model": "doubao-seedream-5-5-261028",
        "base_env": ("IMAGE_GEN_BASE_URL", "ARK_BASE_URL"),
        "api_key_env": ("IMAGE_GEN_API_KEY", "ARK_API_KEY"),
        "model_env": ("IMAGE_GEN_MODEL", "ARK_IMAGE_MODEL"),
    },
    "minimax": {
        "default_base_url": "https://api.minimax.cn/v1",
        "default_model": "MiniMax-H3-Image",
        "base_env": ("IMAGE_GEN_BASE_URL",),
        "api_key_env": ("IMAGE_GEN_API_KEY", "MINIMAX_CN_API_KEY"),
        "model_env": ("IMAGE_GEN_MODEL",),
    },
}
DEFAULT_PROVIDER = "seedream"
# Default to the temp dir so the script works from read-only cwds (e.g. the
# nix-store skill directory). Override with --out-dir.
DEFAULT_OUT_DIR = str(pathlib.Path(tempfile.gettempdir()) / "image-gen")
# MiniMax asks clients to wait at least 600s; Seedream is usually much faster.
DEFAULT_TIMEOUT = 600.0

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


def first_env(names: tuple[str, ...]) -> str:
    for name in names:
        value = os.environ.get(name, "").strip()
        if value:
            return value
    return ""


def resolve_provider(explicit: str | None) -> str:
    name = (explicit or os.environ.get("IMAGE_GEN_PROVIDER") or DEFAULT_PROVIDER).strip().lower()
    if name not in PROVIDERS:
        choices = ", ".join(PROVIDERS)
        raise Fail(f"unknown provider {name!r}; choose one of: {choices}", 2)
    return name


def resolve_api_key(explicit: str | None, provider: str) -> str:
    key = (explicit or first_env(PROVIDERS[provider]["api_key_env"]) or "").strip()
    if not key:
        names = PROVIDERS[provider]["api_key_env"]
        raise Fail(f"no API key: set {names[0]} or pass --api-key", 2)
    return key


def resolve_base_url(explicit: str | None, provider: str) -> str:
    base = (
        explicit
        or first_env(PROVIDERS[provider]["base_env"])
        or PROVIDERS[provider]["default_base_url"]
    )
    base = base.rstrip("/")
    # Accept a bare origin: "--base-url http://host:port" means ".../v1".
    if base.count("/") <= 2:
        base += "/v1"
    return base


def resolve_model(explicit: str | None, provider: str) -> str:
    model = (
        explicit
        or first_env(PROVIDERS[provider]["model_env"])
        or PROVIDERS[provider]["default_model"]
    ).strip()
    if not model:
        raise Fail("model id is empty", 2)
    return model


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


def check_dimensions(args: argparse.Namespace) -> None:
    if bool(args.width) != bool(args.height):
        raise Fail("--width and --height must be passed together", 2)


def build_seedream_body(args: argparse.Namespace, model: str) -> dict:
    body: dict = {
        "model": model,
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


def minimax_size_fields(args: argparse.Namespace) -> dict:
    size = args.size
    if args.width and args.height:
        size = f"{args.width}x{args.height}"
    if not size:
        return {}
    size = size.strip()
    low = size.lower()
    if low == "auto":
        return {}
    if low in ("1k", "2k", "4k"):
        # MiniMax calls the area tiers 1K/2K/4K; the aspect ratio is left to
        # prompt enhancement unless the caller passed an explicit WxH size.
        return {"area": low.upper()}
    if "x" in low:
        parts = low.split("x")
        if len(parts) == 2 and all(part.isdigit() for part in parts):
            return {"size": f"{parts[0]}x{parts[1]}"}
    raise Fail(f"minimax --size must be 1K/2K/4K or <w>x<h>, got {size!r}", 2)


def build_minimax_body(args: argparse.Namespace, model: str) -> dict:
    if args.seed is not None:
        raise Fail("--seed is not supported by the minimax provider", 2)
    body: dict = {
        "model": model,
        "prompt": args.prompt,
        "n": 1,
        "response_format": "url",
        "aigc_watermark": False,
    }
    body.update(minimax_size_fields(args))
    if args.ref:
        body["images"] = [
            {"image_url": data_uri(pathlib.Path(p).expanduser())} for p in args.ref
        ]
    return body


def build_request(args: argparse.Namespace, provider: str, model: str) -> tuple[str, dict]:
    if provider == "seedream":
        return "/images/generations", build_seedream_body(args, model)
    path = "/images/edits" if args.ref else "/images/generations"
    return path, build_minimax_body(args, model)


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
    item = data[0]
    if item.get("error"):
        error = item["error"]
        code = error.get("code") or ""
        message = error.get("message") or "image generation failed"
        label = f"{code}: " if code else ""
        raise Fail(f"image generation failed — {label}{message}", 1)
    return item


def resolve_out(args: argparse.Namespace, ext: str) -> pathlib.Path:
    if args.out:
        out = pathlib.Path(args.out).expanduser()
        if out.is_dir():
            stamp = time.strftime("%Y%m%d-%H%M%S")
            return out / f"image-{stamp}.{ext}"
        return out
    base = pathlib.Path(args.out_dir or DEFAULT_OUT_DIR).expanduser()
    stamp = time.strftime("%Y%m%d-%H%M%S")
    return base / f"image-{stamp}.{ext}"


def run(args: argparse.Namespace) -> int:
    provider = resolve_provider(args.provider)
    api_key = resolve_api_key(args.api_key, provider)
    base = resolve_base_url(args.base_url, provider)
    model = resolve_model(args.model, provider)
    check_dimensions(args)

    if args.check:
        # Config only: no request is sent, so this works against any endpoint
        # and cannot spend quota just to answer "where would this go?".
        path = "/images/edits" if provider == "minimax" and args.ref else "/images/generations"
        print(f"provider : {provider}")
        print(f"endpoint : {base}{path}")
        print(f"model    : {model}")
        print(f"api key  : ****{api_key[-4:]} ({len(api_key)} chars)")
        return 0

    if not args.prompt and not args.prompt_file:
        raise Fail("--prompt or --prompt-file is required", 2)
    if args.prompt_file:
        args.prompt = pathlib.Path(args.prompt_file).expanduser().read_text(encoding="utf-8")

    path, body = build_request(args, provider, model)
    url = f"{base}{path}"
    result = post(url, api_key, body, args.timeout)
    item = pick_item(result)

    if item.get("b64_json"):
        raw = base64.b64decode(item["b64_json"])
    elif item.get("url"):
        raw = fetch_url(item["url"], args.timeout)
    else:
        raise Fail("upstream item carries neither b64_json nor url", 1)

    ext = (item.get("output_format") or result.get("output_format") or "").lower()
    ext = ext or sniff(raw)[0]
    out = unique_path(resolve_out(args, ext))
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_bytes(raw)

    output = {
        "provider": provider,
        "path": str(out.resolve()),
        "bytes": len(raw),
        "model": result_model(body, item),
        "size": item.get("size") or body.get("size") or body.get("area"),
        "usage": result.get("usage"),
    }
    if args.json:
        print(json.dumps(output, ensure_ascii=False))
    else:
        extra = f" · {output['size']}" if output["size"] else ""
        print(f"{output['path']} ({len(raw) // 1024} KiB{extra})")
    return 0


def result_model(body: dict, item: dict) -> str:
    return item.get("model") or body.get("model") or ""


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(
        prog="image-gen",
        description="Generate or edit one image with Seedream or MiniMax.",
    )
    parser.add_argument("--prompt", help="what to draw, or how to edit the references")
    parser.add_argument("--prompt-file", help="read the prompt from a file (UTF-8)")
    parser.add_argument(
        "--size",
        help='Seedream: 1K/1.5K/2K or "<w>x<h>"; MiniMax: 1K/2K/4K or "<w>x<h>"',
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
    parser.add_argument("--seed", type=int, help="sampling seed (Seedream only)")
    parser.add_argument(
        "--provider",
        help=f"seedream or minimax (default: $IMAGE_GEN_PROVIDER or {DEFAULT_PROVIDER})",
    )
    parser.add_argument(
        "--model",
        help="model id (default: $IMAGE_GEN_MODEL or the provider's default)",
    )
    parser.add_argument(
        "--base-url",
        help="API base (default: $IMAGE_GEN_BASE_URL or the provider's public API)",
    )
    parser.add_argument("--api-key", help="bearer token (default: $IMAGE_GEN_API_KEY)")
    parser.add_argument("--out", help="output file, or an existing directory")
    parser.add_argument("--out-dir", help=f"output directory (default: {DEFAULT_OUT_DIR})")
    parser.add_argument("--timeout", type=float, default=DEFAULT_TIMEOUT, help="seconds (default 600)")
    parser.add_argument("--json", action="store_true", help="machine-readable result")
    parser.add_argument("--check", action="store_true", help="print resolved config and stop")
    args = parser.parse_args(argv)

    try:
        return run(args)
    except Fail as exc:
        print(f"image-gen: {exc}", file=sys.stderr)
        return exc.code
    except KeyboardInterrupt:
        return 130


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
