#!/usr/bin/env bash
# Example PAPIRO_OCR_SCRIPT adapter using OCRmyPDF.
#
# Protocol:
#   ocr-ocrmypdf.sh <input_file> <output_prefix> [extra args...]
#
# The input can be an image or a PDF. The script creates:
#   <output_prefix>.txt   full extracted text (UTF-8)
#   <output_prefix>.pdf   final archive PDF
#
# Environment knobs used by this adapter:
#   PAPIRO_OCR_DPI=300        image DPI when the input is not a PDF
#   PAPIRO_OCR_THREADS=...    passed to ocrmypdf -j
#   PAPIRO_OCR_ROTATE=true    enable --rotate-pages
set -euo pipefail

if [ "$#" -lt 2 ]; then
  echo "usage: ocr-ocrmypdf.sh <input> <output_prefix> [extra args...]" >&2
  exit 2
fi

# OCR languages used by this adapter. 与 paperless 一致：中文扫描件为主，保留英文。
LANGS="chi_sim+eng"

src="$1"
out_prefix="$2"
shift 2

out_pdf="${out_prefix}.pdf"
out_txt="${out_prefix}.txt"
mkdir -p "$(dirname "$out_prefix")"

# --output-type pdf: avoid OCRmyPDF's default PDF/A conversion via Ghostscript.
# Ghostscript rewrites skipped pages and mangles some existing content streams
# (e.g. Type 3 fonts with nested scaling), making text render huge and overlapping.
args=(--skip-text --output-type pdf -l "$LANGS")
case "${PAPIRO_OCR_ROTATE:-true}" in
  0|false|FALSE|no|NO|off|OFF) ;;
  *) args+=(--rotate-pages) ;;
esac
if [ -n "${PAPIRO_OCR_THREADS:-}" ]; then
  args+=(-j "$PAPIRO_OCR_THREADS")
fi
tmp=""
cleanup() {
  if [ -n "$tmp" ]; then rm -f "$tmp"; fi
  return 0
}
trap cleanup EXIT

if [ "$(head -c 5 "$src")" != "%PDF-" ]; then
  args+=(--image-dpi "${PAPIRO_OCR_DPI:-300}")
  # Normalize images before OCRmyPDF/img2pdf sees them:
  #   * alpha channel: OCRmyPDF rejects it, so flatten onto white.
  #   * MPO (Multi-Picture Object): phone cameras append a secondary JPEG
  #     (depth/preview) and img2pdf turns every frame into its own PDF page.
  #     Keep only the primary frame so one image yields one page.
  if command -v magick >/dev/null 2>&1; then
    channels="$(magick identify -format '%[channels]' "$src" 2>/dev/null | head -1 || true)"
    has_alpha=false
    case "$channels" in
      *a*) has_alpha=true ;;
    esac
    is_mpo=false
    if command -v exiftool >/dev/null 2>&1; then
      n="$(exiftool -s3 -MPF:NumberOfImages "$src" 2>/dev/null || true)"
      if [ -n "$n" ] && [ "$n" -gt 1 ] 2>/dev/null; then
        is_mpo=true
      fi
    elif LC_ALL=C grep -aq $'MPF\x00' "$src" 2>/dev/null; then
      is_mpo=true
    fi
    if [ "$has_alpha" = true ] || [ "$is_mpo" = true ]; then
      tmp="$(mktemp --suffix=.png)"
      if [ "$has_alpha" = true ]; then
        magick "$src[0]" -background white -alpha remove -alpha off "$tmp"
      else
        magick "$src[0]" "$tmp"
      fi
      src="$tmp"
    fi
  fi
fi
args+=("$@")
args+=("$src" "$out_pdf")

ocrmypdf "${args[@]}"
pdftotext -layout -enc UTF-8 "$out_pdf" "$out_txt"
