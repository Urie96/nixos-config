"""Query the configured SearXNG instance and print results a model can read.

SearXNG's JSON API (https://docs.searxng.org/dev/search_api.html) exposes
engine/category/language/time-range filters that the rpiv-web-tools provider
hard-coded away — they are the whole reason this script exists.

Endpoint auth: SEARXNG_URL (required) + optional SEARXNG_API_KEY, sent as
`Authorization: Bearer` because the instance may sit behind a reverse proxy.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import ssl
import sys
import urllib.error
import urllib.parse
import urllib.request

MAX_RESULTS = 10
MIN_RESULTS = 1
DEFAULT_RESULTS = 5
SNIPPET_CHARS = 400
TAGS = re.compile(r"<[^>]+>")
SPACE_RUN = re.compile(r"\s+")


def die(message: str) -> "NoReturn":  # noqa: F821 - quoted for older type checkers
    print(message, file=sys.stderr)
    raise SystemExit(1)


def ssl_context() -> ssl.SSLContext:
    try:
        import certifi

        return ssl.create_default_context(cafile=certifi.where())
    except Exception:
        return ssl.create_default_context()


def clean(text: str) -> str:
    """Snippets arrive as HTML fragments with newlines; the model reads one
    line per field, so flatten and cap them."""
    plain = SPACE_RUN.sub(" ", html_to_text(text)).strip()
    return plain[:SNIPPET_CHARS]


def html_to_text(text: str) -> str:
    import html

    return html.unescape(TAGS.sub(" ", text or ""))


def base_url() -> str:
    raw = os.environ.get("SEARXNG_URL", "").strip()
    if not raw:
        die(
            "SEARXNG_URL is not set. Export it (e.g. https://search.example.com) "
            "or ask the user for the instance URL."
        )
    parsed = urllib.parse.urlsplit(raw)
    if parsed.scheme not in ("http", "https") or not parsed.netloc:
        die(f"SEARXNG_URL must be an http:// or https:// URL (got: {raw})")
    return raw.rstrip("/")


def search(base: str, params: dict[str, str], timeout: int) -> dict:
    url = f"{base}/search?{urllib.parse.urlencode(params)}"
    headers = {"Accept": "application/json"}
    key = os.environ.get("SEARXNG_API_KEY", "").strip()
    if key:
        headers["Authorization"] = f"Bearer {key}"
    request = urllib.request.Request(url, headers=headers)
    try:
        with urllib.request.urlopen(request, timeout=timeout, context=ssl_context()) as response:
            return json.load(response)
    except urllib.error.HTTPError as error:
        detail = error.read()[:300].decode("utf-8", "replace").strip()
        if error.code == 401:
            die("SearXNG rejected the Bearer token (HTTP 401). Check SEARXNG_API_KEY.")
        if error.code == 403:
            hint = (
                "SearXNG returned 403. This usually means JSON output is disabled — "
                "add 'json' under search.formats in the instance's settings.yml."
            )
            if detail:
                hint = f"{hint} Body: {detail}"
            die(hint)
        message = f"SearXNG search failed (HTTP {error.code})"
        if detail:
            message = f"{message}: {detail}"
        die(message)
    except urllib.error.URLError as error:
        die(f"could not reach {base}/search: {error.reason}")
    except json.JSONDecodeError:
        die(f"{base}/search did not return JSON (is 'json' enabled under search.formats?)")
    raise AssertionError("unreachable")


def main() -> int:
    parser = argparse.ArgumentParser(
        prog="searx-search",
        description="Search the configured SearXNG instance.",
    )
    parser.add_argument("query", nargs="+", help="search query")
    parser.add_argument("--max", type=int, default=DEFAULT_RESULTS, help="1-10 results")
    parser.add_argument("--categories", help="comma separated, e.g. it,news,science")
    parser.add_argument("--engines", help="comma separated, e.g. github,stackoverflow")
    parser.add_argument("--time-range", choices=["day", "week", "month", "year"])
    parser.add_argument("--lang", help="result language, e.g. en, zh-CN, all")
    parser.add_argument("--safe", type=int, choices=[0, 1, 2], default=0)
    parser.add_argument("--json", action="store_true", help="structured output for jq")
    parser.add_argument("--timeout", type=int, default=int(os.environ.get("SEARXNG_TIMEOUT", "20")))
    args = parser.parse_args()

    query = " ".join(args.query).strip()
    if not query:
        parser.error("empty query")

    limit = max(MIN_RESULTS, min(MAX_RESULTS, args.max))

    params = {
        "q": query,
        "format": "json",
        "safesearch": str(args.safe),
    }
    if args.categories:
        params["categories"] = args.categories
    if args.engines:
        params["engines"] = args.engines
    if args.time_range:
        params["time_range"] = args.time_range
    if args.lang:
        params["language"] = args.lang

    payload = search(base_url(), params, args.timeout)
    results = (payload.get("results") or [])[:limit]

    if args.json:
        print(
            json.dumps(
                {
                    "query": query,
                    "results": [
                        {
                            "title": item.get("title", ""),
                            "url": item.get("url", ""),
                            "snippet": clean(item.get("content", "")),
                        }
                        for item in results
                    ],
                },
                ensure_ascii=False,
                indent=2,
            )
        )
        return 0

    if not results:
        print(f'No results found for "{query}".')
        suggestions = payload.get("suggestions") or []
        if suggestions:
            print(f"SearXNG suggests: {', '.join(suggestions)}")
        return 0

    print(f'**Search results for "{query}":**')

    answers = [
        (item.get("answer", "") if isinstance(item, dict) else str(item))
        for item in (payload.get("answers") or [])
    ]
    answers = [answer for answer in answers if answer.strip()]
    if answers:
        print(f"\n**Direct answer:** {' '.join(answers)}")

    print()
    for index, item in enumerate(results, start=1):
        print(f"{index}. **{clean(item.get('title', ''))}**")
        print(f"   {item.get('url', '')}")
        snippet = clean(item.get("content", ""))
        if snippet:
            print(f"   {snippet}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
