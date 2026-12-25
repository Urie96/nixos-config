---
name: web-tools
description: Search the live web and read pages as text, via the user's own SearXNG instance. Use whenever an answer depends on information outside your training data — current library versions, release notes, changelogs, API docs, error messages, pricing, news, "is X still maintained", "what changed in Y". Also use it for any URL the user hands you (docs page, blog post, GitHub file) and before stating a version number, flag name, or function signature you are not sure about. Prefer any available native server-side web search tool (such as web_search or deepseek_web_search) for ordinary requests; use these scripts as the fallback and when you need SearXNG filters, a URL result list, or full page text. Search first, then read the two or three results that actually answer the question. Prefer this over answering from memory.
---

# Live web access

## Tool preference

If the active model has a native server-side web search tool — for example
`web_search` on MiniMax, or `deepseek_web_search` on DeepSeek — prefer it for
ordinary search requests. Use the scripts below when no native tool is
available, when you need to read a URL as page text (`url-to-text`), or when
you need what the server tools do not expose:

- SearXNG filters (`--engines`, `--categories`, `--time-range`, `--lang`);
- a numbered list of `title / url / snippet` results you can pick from;
- the full extracted page text via `url-to-text` (for example to quote or
  compare several pages);
- a visible record of the search/read steps and sources (some harnesses drop
  server-tool calls and citations and keep only the final answer).

Two scripts, resolved relative to this skill directory. Both print plain text
meant to be read, not parsed.

## Search

```bash
scripts/searx-search "nix flake update offline" --max 5
```

SearXNG is a metasearch front end, so it behaves like a search box, not a chat:
short keyword queries (`pathlib glob recursive`, not "how do I make pathlib
glob recursively?") return noticeably better results. Output is a numbered list
of `title / url / snippet`, plus a **Direct answer** line when an engine supplied
one.

| Flag | Why you'd use it |
| --- | --- |
| `--max N` | 1-10 results (default 5). Clamped, not an error. |
| `--categories` | `it`, `news`, `science`, `files`, … — cuts engines that only add noise |
| `--engines` | pin specific engines, e.g. `github,stackoverflow` |
| `--time-range` | `day`, `week`, `month`, `year` — for "latest" / "this year" questions |
| `--lang` | result language, e.g. `zh-CN` |
| `--json` | structured `{query, results:[{title,url,snippet}]}` for piping into `jq` |

Reach for the filters deliberately: a question about a Rust release is far
cheaper as `--time-range month --categories it` than as three broad searches.

## Read

```bash
scripts/url-to-text https://docs.python.org/3/library/pathlib.html
```

Prints a header (`Fetched` / `Title` / `Content-Type`, plus `Final URL` when the
site redirected) and then the page as markdown. All extraction is trafilatura's:
navigation, cookie banners and footers are dropped, headings/lists/tables/links
survive. Use `--raw` when you want the HTML itself.

Article extraction works by scoring paragraphs and keeping the winners. That is
right for docs, blog posts and wiki pages, and wrong for a page that is a *list*
— a blog index, a dashboard, a changelog of one-line entries — where it keeps
each row's summary and throws away the short anchor-only titles that say what the
summaries are about. If a page's output looks like content with its labels
missing, or empty, rerun it with `--mode page`: same library, its
whole-document text pass, which keeps everything (chrome included) flattened to
one line.

| Flag | Why you'd use it |
| --- | --- |
| `--raw` | raw response body, no extraction |
| `--mode` | `auto` (default: article extraction, whole-page text if no article is found), `page` (force whole-page text for index/list pages and dashboards) |
| `--max-lines` / `--max-bytes` | lower the caps (defaults 2000 lines / 51200 bytes) to spend less context |
| `--timeout S` | default 30 |
| `--allow-private` | only when the user really did mean a localhost/lan URL |

Long pages are truncated, and the full text is written to a temp file whose path
is printed in a footer like
`[Content truncated: showing 20 of 149 lines … Full content saved to: /tmp/web-fetch.XXXX/content.txt]`.
Read that file when the truncation cut something you need — do not refetch.

## Workflow

1. `searx-search` for the question.
2. Read the one to three results that plausibly answer it; skip duplicates and
   content farms.
3. Answer, and end with a `Sources:` section of markdown links to every page
   whose claims you used. An answer that quotes a page without linking it is
   unverifiable to the user.

Keep the reading budget honest: two or three pages usually settles a factual
question, and a rejected page still cost context. If the same URL shows up
twice, fetch it once.

## When this is the wrong tool

- **JS-rendered, login-gated, or click-around pages** — the `obscura` MCP drives
  a real browser; `url-to-text` only sees the initial HTML.
- **The page is an image or video** — both scripts refuse binary content types.
- **You already know the answer** — this exists to avoid confident staleness,
  not to add ceremony to things you are sure of.
- **The page builds its links in JavaScript** — a VitePress/Hugo blog index, say:
  the titles and summaries come through, but the post URLs are not in the HTML,
  so do not invent them. Search for the post title, or ask for the URL.

If the harness also exposes native `web_search` / `web_fetch` tools, prefer the
native tool for ordinary questions; the scripts are what expose the SearXNG
filters and the full page text above.

## Failures worth reporting instead of working around

- `SEARXNG_URL is not set` — tell the user; it is their instance setting, not
  something to guess.
- `SearXNG returned 403` — the instance has JSON output disabled
  (`search.formats` in `settings.yml`); a `--json` retry will fail the same way.
- `No results found` — genuine zero hits; rephrase or drop a filter before
  concluding the thing does not exist.
- `refusing to fetch private/loopback host` — the URL came from a page, not from
  the user. Leave it alone.
