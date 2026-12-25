---
name: image-gen
description: "Generate or edit a bitmap image with Seedream or MiniMax. Use when the deliverable is a raster asset — photo, illustration, texture, sprite, mockup, concept art, or an edit of an existing bitmap."
---

# Image generation

`scripts/image-gen` (relative to this skill directory) sends one image request,
writes the result to disk, and prints the absolute path. Image bytes never enter
the transcript — always work with the returned path.

## Configuration

The provider and credentials come from environment variables; CLI flags override
them for a single call.

| Variable | Purpose | Default |
| --- | --- | --- |
| `IMAGE_GEN_PROVIDER` | `seedream` or `minimax` | `seedream` |
| `IMAGE_GEN_BASE_URL` | API base URL | Seedream: `https://ark.cn-beijing.volces.com/api/v3`; MiniMax: `https://api.minimax.cn/v1` |
| `IMAGE_GEN_API_KEY` | bearer token | falls back to `ARK_API_KEY` (Seedream) or `MINIMAX_CN_API_KEY` (MiniMax) |
| `IMAGE_GEN_MODEL` | model id | Seedream: `doubao-seedream-5-5-261028`; MiniMax: `MiniMax-H3-Image` |

Check the resolved configuration once per session:

```bash
scripts/image-gen --check
```

Prints provider, endpoint, model and a masked key. It sends no request, so it
never spends quota. If it reports a missing key, ask the user to set
`IMAGE_GEN_API_KEY` (or the provider fallback); if the endpoint or model is not
the one they expect, ask about `IMAGE_GEN_BASE_URL` / `IMAGE_GEN_MODEL` /
`IMAGE_GEN_PROVIDER`.

## Generate

```bash
scripts/image-gen --prompt "a red fox in fresh snow, watercolor, soft morning light" --size 2K
```

To select a provider explicitly for one call:

```bash
IMAGE_GEN_PROVIDER=minimax IMAGE_GEN_MODEL=MiniMax-H3-Image \
  scripts/image-gen --prompt "a red fox in fresh snow, watercolor, soft morning light" --size 1K
```

## Edit, or condition on references

```bash
scripts/image-gen \
  --prompt "Image 1: edit target. Same fox, now in a forest at dusk; change only the background and lighting, keep the pose and fur pattern unchanged." \
  --ref /abs/path/fox.png \
  --size 2K
```

- `--ref` is repeatable. Seedream accepts up to 10 references; MiniMax up to 16
  (the script switches MiniMax to `/images/edits` automatically). The script
  reads any local file and encodes it itself, so paths outside cwd are fine and
  no data-URI plumbing is needed. Formats: png, jpeg, webp, bmp, tiff, gif,
  heic (MiniMax accepts jpg, jpeg, png, webp, heic, heif).
- To iterate on a previous result, pass its saved path back as `--ref`.

## Before every call

1. **Intent — generate or edit?** No `--ref`, or references used only for
   style/composition/mood → generate. Modify an existing image while preserving
   most of it → edit. When unsure, assume a new image unless the user clearly
   asked to change an existing one.
2. **Strategy — one asset or many?** One image per call; the script has no `n`.
   For several distinct assets, make several calls with distinct prompts. Never
   try to cover distinct subjects with one prompt.
3. **Inputs — what must the prompt preserve?** Collect exact text,
   constraints/avoid items, and every reference image's role. Ask only when a
   missing detail blocks a usable result; otherwise proceed.

Inspect reference images with the `read` tool before describing their details or
deciding what to preserve. If viewing is unavailable, rely on the user's
description and disclose that limitation.

## Prompt structure

Order the prompt as: **scene/backdrop → subject → key details → constraints →
intended use.** For complex requests, use short labeled lines instead of one long
paragraph:

```text
Use case: <product-mockup, ui-mockup, illustration, photorealistic, concept-art>
Asset type: <where the asset will be used>
Primary request: <the main ask>
Input images: <Image 1: role; Image 2: role>   (only when passing --ref)
Scene/backdrop: <environment>
Subject: <main subject>
Style/medium: <photo / illustration / 3D / etc.>
Composition/framing: <wide / close / top-down; placement; negative space>
Lighting/mood: <lighting + mood>
Color palette: <palette notes>
Materials/textures: <surface details>
Text (verbatim): "<exact text>"
Constraints: <must keep / must avoid>
```

The labels are scaffolding, not a required form. Keep only the lines that
materially improve the request. Describe visible choices rather than relying on
mood words alone: framing, scale, materials, light direction. For people, clarify
gaze, pose, and interaction with objects. For website assets, derive crop and
text-safe space from the actual layout; for photorealism, ask for a photograph
and name the real-world textures.

Long or quote-heavy prompts are safer in a file: `--prompt-file path/to/spec.txt`
avoids shell quoting entirely.

## Specificity policy

- If the user's prompt is already **specific and detailed**, normalize it into a
  clean spec — do not add creative requirements it didn't ask for.
- If the prompt is **generic**, add tasteful detail only when it materially
  improves the output.

Allowed augmentation: composition/framing cues, polish-level or intended-use
hints, practical layout guidance, reasonable scene concreteness. Do **not** add:
extra characters/props not implied, brand palettes/slogans/story beats not
implied, or arbitrary left/right placement the layout doesn't support.

## Text inside images

- Put literal text in quotes, preserving its language, capitalization, and
  punctuation; specify typography (style, size, color, placement).
- State how many times each string should appear and whether extra text is
  allowed; for exact-copy tasks, use only the supplied wording.
- Spell uncommon words letter-by-letter when accuracy matters; require verbatim
  rendering. Neither provider exposes a quality knob, so re-prompt with larger
  text or a simpler layout when small text comes out illegible.

## Editing and multi-image conditioning

- Label every reference by index and role: `Image 1: edit target`,
  `Image 2: style reference`. Do not assume every reference is an edit target.
- For edits, state invariants explicitly — `change only X; keep Y unchanged` —
  and **repeat them on every iteration** to reduce drift.
- For a series, reuse an accepted character or product reference and state the
  features shared across assets.
- For compositing, describe how images interact: `place the subject from Image 2
  into Image 1; match lighting, perspective, and scale`.
- Prompting alone cannot guarantee pixel-identical preservation; for that, keep
  the original and composite the accepted edit downstream.

## Parameters that matter

- `--provider` — `seedream` or `minimax` (`$IMAGE_GEN_PROVIDER` overrides;
  default `seedream`).
- `--model` — model id (`$IMAGE_GEN_MODEL` overrides). Defaults:
  `doubao-seedream-5-5-261028` for Seedream, `MiniMax-H3-Image` for MiniMax.
  Use a deployment id (`ep-…`) when the endpoint expects one.
- `--base-url` — API base (`$IMAGE_GEN_BASE_URL` overrides; defaults per
  provider above).
- `--api-key` — bearer token, normally from `$IMAGE_GEN_API_KEY` (fallback
  `ARK_API_KEY` / `MINIMAX_CN_API_KEY`).
- `--size` — provider-specific, and the two syntaxes must not be mixed:
  - **Seedream:** a tier token (`1K`, `1.5K`, `2K`) or `"<w>x<h>"`. A tier is an
    area budget, not a fixed shape: the model picks the dimensions (`1K` can
    return `1024x1024` or `1424x800`). Use `"<w>x<h>"` when the exact aspect
    ratio matters. Minimum total area is **921600 px**, so `512x512` fails.
  - **MiniMax:** `1K`, `2K`, or `4K` (sent as `area`, aspect ratio decided by
    prompt enhancement), or `"<w>x<h>"` (sent as `size`). Omitting `--size`
    defaults to MiniMax's `4K` area; prefer `1K`/`2K` unless 4K is needed.
  - Billing scales with pixels: ~`1024x1024` ≈ 4096 output tokens,
    `2048x2048` ≈ 16384 — pick the smallest tier that satisfies the use.
- `--width` / `--height` — explicit pixel dimensions; pass both together.
- `--seed` — Seedream only; MiniMax rejects it.
- `--out` writes to a file (or an existing directory); otherwise the image lands
  in `$TMPDIR/image-gen/image-<timestamp>.<ext>` (usually `/tmp/image-gen/`),
  so the script works from read-only cwds too. `--out-dir` picks another
  directory. Existing files are never overwritten: a collision becomes
  `<name>-v2.<ext>`.
- `--json` prints `{provider, path, bytes, model, size, usage}` for scripting.
- There is no `n` and no `quality` knob in this script.
- Requests are not idempotent: a timeout or retry may generate and bill again.
  Inspect the result before retrying.

## Iterate deliberately

Start from a clean base prompt, then make **one targeted change at a time**.
After each output, inspect subject, style, composition, text accuracy, and edit
invariants before reporting success or iterating. Prefer a single focused
follow-up over rewriting the whole prompt, and base each correction on an
observed defect while preserving what already works.

## After generating

Open the file with the `read` tool before judging it; a saved path alone does not
establish that you looked. Then render it in your reply as
`![alt](/abs/path.png)` so the UI displays it, and report the returned path —
filename collisions may have changed the actual name.

For project-bound assets, copy or save the final into the project and update
consuming references when integration is requested. Preserve existing sibling
assets unless replacement was asked for, and preserve alpha when converting
transparent images.

## When not to use

- Icons, logos, diagrams, charts, or anything matching an existing repo
  vector/CSS asset set — edit those source files directly.
- Deterministic output the user will diff or edit textually.
- A small project-local asset edit where an editable native source already exists.

## Failure messages

- `404 UnsupportedModel` / `InvalidEndpointOrModel` — the model id is not served
  by this endpoint; check `--model` / `IMAGE_GEN_MODEL` against what the user's
  account exposes.
- `401` / `403` — the key is rejected: wrong value, wrong provider/base URL, or
  not enabled for image generation. Ask the user to confirm the key, then
  re-run `--check`.
- `InvalidParameter: … image area must be at least 921600 pixels` — Seedream:
  raise `--size`.
- MiniMax `invalid params, ... (2013)` — bad size/aspect ratio, too many
  references, or an unsupported field; quote the provider message when
  reporting.
- MiniMax HTTP 402 — balance or plan quota exhausted (`1008`, `2053`, `2067`,
  `2068` in the message); 422 — content safety (`1026` / `1027`); 429 — rate
  limit (`1002` / `2056`).
- Upstream errors are printed with the provider's own `code` and `message`;
  quote the message when reporting, it usually names the offending parameter.
