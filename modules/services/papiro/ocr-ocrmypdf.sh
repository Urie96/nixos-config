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

if [[ $# -lt 2 ]]; then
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

# 用 bash 内建 read 读魔数，避免为 head 再 fork 两次。
magic=""
IFS= read -r -n 5 magic < "$src" || true
is_pdf=false
if [[ $magic == '%PDF-' ]]; then is_pdf=true; fi

# 每一页都已有可提取文本的 PDF 不需要 OCR：直接保留原文件。
# OCRmyPDF 即使带 --skip-text 也会在开始前拒绝带数字签名的 PDF
# （DigitalSignatureError），而这里直接复制既保留签名又省一次重写。
if [[ $is_pdf == true ]]; then
  # 用纯 bash 解析 Pages，不依赖 awk（papiro-ocr wrapper 的 PATH 里没有 awk）。
  pages=""
  while IFS= read -r line; do
    case $line in
      Pages:*) pages=${line#Pages:}; pages=${pages//[[:space:]]/}; break ;;
    esac
  done < <(pdfinfo "$src" 2>/dev/null)
  if [[ $pages =~ ^[0-9]+$ ]] && (( pages > 0 )) &&
     pdftotext -layout -enc UTF-8 "$src" "$out_txt" 2>/dev/null; then
    # 一次提取全部页文本（比逐页起 pdftotext 快得多），按 pdftotext 的换页符 \f 切分。
    mapfile -d $'\f' -t page_texts < "$out_txt"
    # pdftotext 每页末尾输出一个 \f，最后会多出一个空元素。
    if [[ ${#page_texts[@]} -eq $((pages + 1)) ]]; then
      if [[ -z ${page_texts[$pages]//[[:space:]]/} ]]; then unset 'page_texts[pages]'; fi
    fi
    all_text=true
    if [[ ${#page_texts[@]} -ne $pages ]]; then
      all_text=false
    else
      for page_text in "${page_texts[@]}"; do
        if [[ -z ${page_text//[[:space:]]/} ]]; then
          all_text=false
          break
        fi
      done
    fi
    if [[ $all_text == true ]]; then
      cp -- "$src" "$out_pdf"
      exit 0
    fi
  fi
fi

# --output-type pdf: 避免 OCRmyPDF 默认用 Ghostscript 转 PDF/A 时改写内容流
# （例如嵌套缩放的 Type 3 字体会被弄成巨大且重叠的文字）。
args=(--skip-text --output-type pdf -l "$LANGS")
case "${PAPIRO_OCR_ROTATE:-true}" in
  0|false|FALSE|no|NO|off|OFF) ;;
  *) args+=(--rotate-pages) ;;
esac
if [[ -n ${PAPIRO_OCR_THREADS:-} ]]; then
  args+=(-j "$PAPIRO_OCR_THREADS")
fi
tmp=""
cleanup() {
  if [[ -n $tmp ]]; then rm -f "$tmp"; fi
  return 0
}
trap cleanup EXIT

if [[ $is_pdf == false ]]; then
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
