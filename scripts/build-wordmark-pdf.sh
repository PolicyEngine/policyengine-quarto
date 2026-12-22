#!/usr/bin/env bash
# Rebuild the vector PDF wordmark that xelatex includes in the PDF title block.
# The PDF is committed so rendering a paper needs no SVG conversion step; run
# this script whenever the SVG changes, then commit both files.
# scripts/check.sh fails unless fewer than 0.1% of the pixels in a 96 dpi
# rendering of this PDF differ from a fresh conversion of the SVG by more than
# 2% in any colour channel.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
assets="$root/_extensions/policyengine/assets/policyengine-wordmark-assets"

# Default to a fixed epoch for Cairo's CreationDate. Callers can set
# SOURCE_DATE_EPOCH to use a different epoch.
SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-0}" rsvg-convert \
  --format=pdf \
  --output="$assets/policyengine-wordmark.pdf" \
  "$assets/policyengine-wordmark.svg"

echo "Wrote $assets/policyengine-wordmark.pdf"
