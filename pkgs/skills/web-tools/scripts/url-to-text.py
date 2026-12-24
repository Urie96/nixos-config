"""Fetch one URL and print it as text a model can read.

Three jobs, all of which the old rpiv-web-tools `web_fetch` used to do:

  1. refuse what we cannot read (non-http schemes, binary content types,
     private/loopback hosts a page might have talked us into)
  2. turn HTML into readable markdown (trafilatura, instead of a regex
     tag-stripper that drags the nav bar and cookie banner along)
  3. keep long pages out of the context window: truncate, and spill the full
     body to a temp file whose path is printed so the agent can read the rest

The private-host check is a guardrail against accidents (a URL lifted from a
page pointing at 169.254.169.254, say), NOT a security boundary: an agent with
a shell can curl directly. --allow-private exists for the honest case where the
user really does want localhost.

Transport is curl, not urllib: real sites care. Wikipedia answers HTTP/2 with
200 and the same headers over HTTP/1.1 with 403, and urllib speaks 1.1 only.
curl also brings gzip/br decoding, redirect handling and the Nix CA bundle for
free, so everything above the transport can stay plain python.
"""

from __future__ import annotations

import argparse
import html
import ipaddress
import re
import shutil
import subprocess
import sys
import tempfile
import urllib.parse
from pathlib import Path

from trafilatura import extract, html2txt

DEFAULT_MAX_LINES = 2000
DEFAULT_MAX_BYTES = 51200
DEFAULT_TIMEOUT = 30
USER_AGENT = "Mozilla/5.0 (compatible; pi-web-tools/1.0)"
ACCEPT = "text/html,application/xhtml+xml,application/xml;q=0.9,text/plain;q=0.8,*/*;q=0.5"
BINARY_PREFIXES = ("image/", "video/", "audio/")
TITLE_RE = re.compile(r"<title[^>]*>(.*?)</title>", re.IGNORECASE | re.DOTALL)
# Substituted at build time (see default.nix); the PATH lookup keeps the script
# runnable straight from the repo.
CURL = "@CURL@"
META_CHARSET_RE = re.compile(
    rb"""<meta[^>]+charset\s*=\s*["']?\s*([a-zA-Z0-9_\-]+)""", re.IGNORECASE
)


def die(message: str) -> "NoReturn":  # noqa: F821 - quoted for older type checkers
    print(message, file=sys.stderr)
    raise SystemExit(1)


# --------------------------------------------------------------------------
# host guard
# --------------------------------------------------------------------------


def is_private_host(hostname: str) -> bool:
    """True for loopback / RFC1918 / link-local / unique-local literals.

    Literal only: no DNS resolution, so a public name that resolves inward
    still gets through. That is a deliberate ceiling, documented above.
    """
    host = hostname.strip("[]").lower().rstrip(".")

    if not host or host == "localhost" or host.endswith(".localhost"):
        return True

    try:
        address = ipaddress.ip_address(host)
    except ValueError:
        address = None

    if address is not None:
        mapped = getattr(address, "ipv4_mapped", None)
        if mapped is not None:
            address = mapped
        return any(
            (
                address.is_private,
                address.is_loopback,
                address.is_link_local,
                address.is_unspecified,
                address.is_reserved,
            )
        )

    # Shortened IPv4 forms (127.1, 2130706433) and other numeric-only hosts are
    # ambiguous; treat them as private rather than guessing.
    parts = host.split(".")
    if all(part.isdigit() for part in parts) and host.replace(".", "").isdigit():
        return True
    return False


# --------------------------------------------------------------------------
# fetch
# --------------------------------------------------------------------------


def curl_binary() -> str:
    if Path(CURL).exists():
        return CURL
    return shutil.which("curl") or "curl"


def fetch(url: str, timeout: int) -> tuple[bytes, str, str]:
    """Return (body, content_type, final_url). Raises on non-2xx."""
    workdir = Path(tempfile.mkdtemp(prefix="web-fetch."))
    body_path = workdir / "body"
    header_path = workdir / "headers"
    try:
        completed = subprocess.run(
            [
                curl_binary(),
                "--silent",
                "--show-error",
                "--location",
                "--compressed",
                "--max-time",
                str(timeout),
                "--user-agent",
                USER_AGENT,
                "--header",
                f"Accept: {ACCEPT}",
                "--header",
                "Accept-Language: en-US,en;q=0.9",
                "--dump-header",
                str(header_path),
                "--output",
                str(body_path),
                "--write-out",
                "%{http_code}\t%{url_effective}",
                url,
            ],
            capture_output=True,
            text=True,
            timeout=timeout + 10,
        )
        if completed.returncode != 0:
            reason = completed.stderr.strip() or f"curl exit {completed.returncode}"
            die(f"request to {url} failed: {reason}")

        status, _, final_url = completed.stdout.partition("\t")
        body = body_path.read_bytes()
        final_url = final_url.strip() or url

        if not status.startswith("2"):
            # Enough of the error page to be informative, without dumping HTML.
            detail = clean(html_to_text(body[:2000].decode("utf-8", "replace")))[:200]
            die(f"HTTP {status} for {url}{': ' + detail if detail else ''}")

        headers = header_path.read_text(encoding="utf-8", errors="replace")
        content_type = ""
        for line in headers.splitlines():
            if line.lower().startswith("content-type:"):
                content_type = line.split(":", 1)[1].strip()
        return body, content_type, final_url
    finally:
        shutil.rmtree(workdir, ignore_errors=True)


def html_to_text(text: str) -> str:
    return html.unescape(re.sub(r"<[^>]+>", " ", text or ""))


def clean(text: str) -> str:
    return re.sub(r"\s+", " ", text).strip()


def decode(body: bytes, content_type: str) -> str:
    """Honour the declared charset, then a <meta charset> sniff, then UTF-8.

    Getting this wrong is visible: a GBK or Shift-JIS page read as UTF-8 comes
    out as mojibake, and the model then reports the mojibake as fact.
    """
    declared = re.search(r"charset\s*=\s*\"?([\w\-]+)", content_type, re.IGNORECASE)
    candidates = []
    if declared:
        candidates.append(declared.group(1))
    sniffed = META_CHARSET_RE.search(body[:4096])
    if sniffed:
        candidates.append(sniffed.group(1).decode("ascii", "ignore"))
    candidates += ["utf-8", "latin-1"]

    for charset in candidates:
        try:
            return body.decode(charset)
        except (LookupError, UnicodeDecodeError):
            continue
    return body.decode("utf-8", "replace")


# --------------------------------------------------------------------------
# text
# --------------------------------------------------------------------------


def extract_text(document: str, url: str, is_html: bool, mode: str = "auto") -> str:
    """Extraction is entirely trafilatura's job.

    `auto` runs its article pipeline (structural selection, prune rules, link
    density, then its own escalation and jusText fallbacks) and drops to
    `html2txt` — the library's clean-everything text pass — when the page has no
    extractable article. `page` forces that second path, which is what list and
    dashboard pages need: they have no article for the scorer to find, and its
    pruning throws away the short anchor-only titles that label each row.

    `html2txt` returns one flat line with block boundaries collapsed to spaces.
    That is the library's format, kept as-is rather than re-split by hand; byte
    truncation still bounds the output.
    """
    if not is_html:
        return document

    if mode == "page":
        return html2txt(document)

    body = extract(
        document,
        url=url,
        output_format="markdown",
        include_links=True,
        include_tables=True,
        favor_recall=True,
    )
    if body and body.strip():
        return body
    return html2txt(document)


def page_title(document: str) -> str:
    match = TITLE_RE.search(document)
    if not match:
        return ""
    return " ".join(html.unescape(match.group(1)).split())


def truncate(text: str, max_lines: int, max_bytes: int) -> tuple[str, bool]:
    lines = text.splitlines()
    kept = "\n".join(lines[:max_lines])
    encoded = kept.encode()
    if len(encoded) > max_bytes:
        # Cut on a byte budget, then repair the trailing partial character.
        kept = encoded[:max_bytes].decode("utf-8", "ignore")
    return kept, len(lines) > max_lines or len(encoded) > max_bytes


# --------------------------------------------------------------------------
# main
# --------------------------------------------------------------------------


def main() -> int:
    parser = argparse.ArgumentParser(
        prog="url-to-text",
        description="Fetch a URL and print it as readable text.",
    )
    parser.add_argument("url")
    parser.add_argument("--raw", action="store_true", help="raw response body, no extraction")
    parser.add_argument("--max-lines", type=int, default=DEFAULT_MAX_LINES)
    parser.add_argument("--max-bytes", type=int, default=DEFAULT_MAX_BYTES)
    parser.add_argument("--timeout", type=int, default=DEFAULT_TIMEOUT)
    parser.add_argument("--allow-private", action="store_true")
    parser.add_argument(
        "--mode",
        choices=["auto", "page"],
        default="auto",
        help="auto: trafilatura article extraction, falling back to whole-page text; "
        "page: whole-page text (for index/list pages that have no article)",
    )
    args = parser.parse_args()

    parts = urllib.parse.urlsplit(args.url)
    if args.max_lines < 1 or args.max_bytes < 1 or args.timeout < 1:
        die("--max-lines, --max-bytes and --timeout must be positive")
    if parts.scheme not in ("http", "https") or not parts.hostname:
        die(f"only http and https URLs are supported (got: {args.url})")
    if not args.allow_private and is_private_host(parts.hostname):
        die(
            f"refusing to fetch private/loopback host: {parts.hostname} "
            "(pass --allow-private if the user really meant it)"
        )

    body, content_type, final_url = fetch(args.url, args.timeout)
    mime = content_type.split(";")[0].strip().lower() or "unknown"
    if mime.startswith(BINARY_PREFIXES):
        die(f"unsupported content type: {content_type} (this tool returns text only)")

    document = decode(body, content_type)
    title = page_title(document) if "html" in mime else ""
    text = (
        document
        if args.raw
        else extract_text(document, final_url, "html" in mime, args.mode)
    )

    print(f"**Fetched:** {args.url}")
    # Trailing-slash normalisation is curl noise, not a redirect worth showing.
    if final_url.rstrip("/") != args.url.rstrip("/"):
        print(f"**Final URL:** {final_url}")
    if title:
        print(f"**Title:** {title}")
    print(f"**Content-Type:** {content_type or 'unknown'}")
    print()

    shown, truncated = truncate(text, args.max_lines, args.max_bytes)
    if not truncated:
        print(shown)
        return 0

    print(shown)
    full_dir = Path(tempfile.mkdtemp(prefix="web-fetch.", dir=tempfile.gettempdir()))
    full_path = full_dir / "content.txt"
    full_path.write_text(text, encoding="utf-8")

    total_lines = len(text.splitlines())
    total_bytes = len(text.encode())
    shown_lines = len(shown.splitlines())
    shown_bytes = len(shown.encode())
    print(
        f"\n[Content truncated: showing {shown_lines} of {total_lines} lines "
        f"({shown_bytes} of {total_bytes} bytes). "
        f"{total_lines - shown_lines} lines ({total_bytes - shown_bytes} bytes) omitted. "
        f"Full content saved to: {full_path}]"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
