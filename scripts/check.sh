#!/usr/bin/env bash
# Validate the wordmark assets, then render test documents in every paper
# format with and without the wordmark and check each title block. Needs
# Quarto, XeLaTeX, xmllint, rsvg-convert, Poppler and ImageMagick.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
assets="$root/_extensions/policyengine/assets/policyengine-wordmark-assets"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

failures=0
ok() { printf 'ok - %s\n' "$1"; }
not_ok() {
  printf 'not ok - %s\n' "$1"
  failures=$((failures + 1))
}
check() {
  local description="$1"
  shift
  if "$@"; then ok "$description"; else not_ok "$description"; fi
}
has() { grep -qF -- "$2" "$1"; }
lacks() {
  local result=0
  grep -qF -- "$2" "$1" || result=$?
  [[ "$result" == 1 ]]
}
pdf_has_line() { pdftotext "$1" - | grep -Fx -- "$2" >/dev/null; }

# The SVG assets must parse as XML; rsvg-convert and browsers reject a
# comment that contains a double hyphen.
while IFS= read -r svg; do
  check "$svg parses as XML" xmllint --noout "$root/$svg"
done < <(git -C "$root" ls-files '*.svg')

# The committed PDF must still be the conversion of the SVG. Rebuild it and
# rasterize both PDFs with the same pdftoppm, so antialiasing matches and any
# difference is content. A fresh conversion with the same librsvg matches to
# the pixel; recolouring the wordmark (#2C7A7B to #319795), dropping a letter
# or changing the bands' fill-opacity moves 0.5-1.5% of pixels at 2% fuzz, so
# the bar is 0.1%. Each step fails closed: this runs under `if`, where
# `set -e` is off.
pdf_matches_svg() {
  local shipped="$assets/policyengine-wordmark.pdf" shipped_size fresh_size
  local shipped_pages fresh_pages dimensions width height differing compare_status=0
  rsvg-convert --format=pdf --output="$work/fresh.pdf" \
    "$assets/policyengine-wordmark.svg" || return 1
  # pdftoppm -singlefile rasterizes page 1 only, so each file must have one.
  shipped_pages="$(pdfinfo "$shipped" | sed -n 's/^Pages: *//p')" || return 1
  fresh_pages="$(pdfinfo "$work/fresh.pdf" | sed -n 's/^Pages: *//p')" || return 1
  if [[ "$shipped_pages" != 1 || "$fresh_pages" != 1 ]]; then
    printf '# pages: shipped %s, rebuilt %s\n' \
      "${shipped_pages:-unknown}" "${fresh_pages:-unknown}"
    return 1
  fi
  shipped_size="$(pdfinfo "$shipped" | sed -n 's/^Page size: *//p')" || return 1
  fresh_size="$(pdfinfo "$work/fresh.pdf" | sed -n 's/^Page size: *//p')" || return 1
  if [[ -z "$shipped_size" || "$shipped_size" != "$fresh_size" ]]; then
    printf '# page size: shipped %s, rebuilt %s\n' \
      "${shipped_size:-unknown}" "${fresh_size:-unknown}"
    return 1
  fi
  pdftoppm -singlefile -png -r 96 "$shipped" "$work/shipped" || return 1
  pdftoppm -singlefile -png -r 96 "$work/fresh.pdf" "$work/fresh" || return 1
  dimensions="$(identify -format '%w %h' "$work/shipped.png")" || return 1
  read -r width height <<<"$dimensions" || return 1
  differing="$(compare -metric AE -fuzz 2% "$work/shipped.png" "$work/fresh.png" null: 2>&1)" || compare_status=$?
  if ((compare_status > 1)); then
    printf '# compare failed: %s\n' "$differing"
    return 1
  fi
  differing="${differing%% *}"
  printf '# %s of %s pixels differ from a fresh conversion\n' "$differing" "$((width * height))"
  awk -v d="$differing" -v n="$((width * height))" \
    'BEGIN { exit !(d ~ /^[0-9]+([.][0-9]+)?([eE][+-]?[0-9]+)?$/ && n > 0 && d / n < 0.001) }'
}
check "policyengine-wordmark.pdf matches a fresh conversion of the SVG" pdf_matches_svg

project="$work/project"
mkdir -p "$project"
cp -R "$root/_extensions" "$project/"
printf 'project:\n  type: default\n' >"$project/_quarto.yml"

render() {
  local log="$work/$1.log"
  local stem="${2:-paper}"
  if (cd "$project" && quarto render "$1/$stem.qmd" -M keep-tex:true) >"$log" 2>&1; then
    ok "$1 renders"
  else
    not_ok "$1 renders"
    sed 's/^/    /' "$log"
    return 1
  fi
}

wordmark_tex=']{policyengine-wordmark-assets/policyengine-wordmark.pdf}'
wordmark_svg='policyengine-wordmark-assets/policyengine-wordmark.svg'
wordmark_html="<img class=\"policyengine-wordmark\" src=\"$wordmark_svg\" alt=\"PolicyEngine\">"
theme_affiliation_tex='\color{policyenginemuted} PolicyEngine\par}'
affiliation_html='<span class="affiliation">PolicyEngine</span>'

# The shipped example: wordmark by default, author affiliation kept.
mkdir -p "$project/example"
cp "$root/example/paper.qmd" "$project/example/"
if render example; then
  d="$project/example"
  check "example PDF includes the wordmark" has "$d/paper.tex" "$wordmark_tex"
  check "example PDF exists" test -s "$d/paper.pdf"
  check "example HTML includes the wordmark" has "$d/paper.html" "$wordmark_html"
  check "example HTML wordmark file sits beside the page" test -s "$d/$wordmark_svg"
  check "example HTML keeps the author affiliation" has "$d/paper.html" "$affiliation_html"
fi

case_document() {
  mkdir -p "$project/$1"
  cat >"$project/$1/${2:-paper}.qmd"
}

# Exercise a document and a sibling SVG with the same basename as the wordmark.
# Without author affiliations, the wordmark replaces the theme byline.
case_document no-affiliation policyengine-wordmark <<'EOF'
---
title: "No affiliation"
author: Ada Example
format:
  policyengine-paper-pdf: default
  policyengine-paper-html: default
---
Body.
EOF
d="$project/no-affiliation/policyengine-wordmark"
authored_svg='<svg xmlns="http://www.w3.org/2000/svg"><title>Local artwork</title></svg>'
printf '%s\n' "$authored_svg" >"$d.svg"
if render no-affiliation policyengine-wordmark; then
  check "no-affiliation PDF includes the wordmark" has "$d.tex" "$wordmark_tex"
  check "no-affiliation PDF preserves the wordmark text" pdf_has_line "$d.pdf" PolicyEngine
  check "no-affiliation PDF omits the theme byline" lacks "$d.tex" "$theme_affiliation_tex"
  check "no-affiliation HTML includes the wordmark" has "$d.html" "$wordmark_html"
  check "no-affiliation HTML omits the theme byline" lacks "$d.html" "policyengine-affiliations"
  check "render preserves the authored SVG" has "$d.svg" "$authored_svg"
fi

# An author affiliation other than the fallback prints beside the wordmark.
case_document author-affiliation <<'EOF'
---
title: "Author affiliation"
author:
  - name: Ada Example
    affiliations:
      - name: Example University
format:
  policyengine-paper-pdf: default
  policyengine-paper-html: default
---
Body.
EOF
if render author-affiliation; then
  d="$project/author-affiliation"
  check "author-affiliation PDF includes the wordmark" has "$d/paper.tex" "$wordmark_tex"
  check "author-affiliation PDF prints the author affiliation" pdf_has_line "$d/paper.pdf" "Example University"
  check "author-affiliation HTML includes the wordmark" has "$d/paper.html" "$wordmark_html"
  check "author-affiliation HTML prints the author affiliation" has "$d/paper.html" '<span class="affiliation">Example University</span>'
fi

# A theme whose fallback affiliation differs from the wordmark's text keeps
# that byline beside the wordmark. Quarto 1.9 replaces the theme map from
# metadata-files with a document's own map (1.11 merges them), so the case
# copies the whole shipped map and changes only the affiliation.
{
  printf -- '---\ntitle: "Theme affiliation"\nauthor: Ada Example\n'
  sed 's/^  affiliation: PolicyEngine$/  affiliation: Example Institute/' \
    "$root/_extensions/policyengine/theme-policyengine.yml"
  printf 'format:\n  policyengine-paper-pdf: default\n  policyengine-paper-html: default\n---\nBody.\n'
} | case_document theme-affiliation
if render theme-affiliation; then
  d="$project/theme-affiliation"
  check "theme-affiliation fixture changes the affiliation" has "$d/paper.qmd" "affiliation: Example Institute"
  check "theme-affiliation PDF includes the wordmark" has "$d/paper.tex" "$wordmark_tex"
  check "theme-affiliation PDF prints the theme byline" pdf_has_line "$d/paper.pdf" "Example Institute"
  check "theme-affiliation HTML includes the wordmark" has "$d/paper.html" "$wordmark_html"
  check "theme-affiliation HTML prints the theme byline" has "$d/paper.html" '<span class="affiliation">Example Institute</span>'
fi

# `wordmark: false` removes it from both formats and restores the byline.
case_document opt-out <<'EOF'
---
title: "Opt out"
author: Ada Example
wordmark: false
format:
  policyengine-paper-pdf: default
  policyengine-paper-html: default
---
Body.
EOF
if render opt-out; then
  d="$project/opt-out"
  check "opt-out PDF omits the wordmark" lacks "$d/paper.tex" "policyengine-wordmark"
  check "opt-out PDF prints the theme byline" has "$d/paper.tex" "$theme_affiliation_tex"
  check "opt-out HTML omits the wordmark" lacks "$d/paper.html" "policyengine-wordmark"
  check "opt-out HTML prints the theme byline" has "$d/paper.html" "$affiliation_html"
fi

# A format-level `wordmark: false` affects only that format.
case_document pdf-opt-out <<'EOF'
---
title: "PDF opt out"
author: Ada Example
format:
  policyengine-paper-pdf:
    wordmark: false
  policyengine-paper-html: default
---
Body.
EOF
if render pdf-opt-out; then
  d="$project/pdf-opt-out"
  check "pdf-opt-out PDF omits the wordmark" lacks "$d/paper.tex" "policyengine-wordmark"
  check "pdf-opt-out PDF prints the theme byline" has "$d/paper.tex" "$theme_affiliation_tex"
  check "pdf-opt-out HTML includes the wordmark" has "$d/paper.html" "$wordmark_html"
  check "pdf-opt-out HTML omits the theme byline" lacks "$d/paper.html" "policyengine-affiliations"
fi

# Self-contained HTML embeds the SVG instead of linking it.
case_document embedded <<'EOF'
---
title: "Embedded"
author: Ada Example
format:
  policyengine-paper-html:
    embed-resources: true
---
Body.
EOF
if render embedded; then
  d="$project/embedded"
  check "embedded HTML inlines the wordmark" has "$d/paper.html" 'class="policyengine-wordmark" src="data:image/svg+xml;base64,'
  check "embedded HTML does not link the wordmark file" lacks "$d/paper.html" "src=\"$wordmark_svg\""
fi

# The base extension's HTML format shares the partials. Its PDF format is not
# rendered here: it already failed before the wordmark, because Quarto
# resolves its policyengine-font-dir to an extension path that pandoc escapes.
case_document base-html <<'EOF'
---
title: "Base HTML"
author: Ada Example
format:
  policyengine-html: default
---
Body.
EOF
if render base-html; then
  check "base-html includes the wordmark" has "$project/base-html/paper.html" "$wordmark_html"
  check "base-html wordmark file sits beside the page" test -s "$project/base-html/$wordmark_svg"
fi

# Projects with an output directory copy the wordmark beside the page.
site="$work/site"
mkdir -p "$site/papers"
cp -R "$root/_extensions" "$site/"
printf 'project:\n  type: website\n  output-dir: _site\n' >"$site/_quarto.yml"
printf -- '---\ntitle: Home\n---\n' >"$site/index.qmd"
printf -- '---\ntitle: "In a website"\nformat: policyengine-paper-html\n---\nBody.\n' >"$site/papers/paper.qmd"
if (cd "$site" && quarto render) >"$work/site.log" 2>&1; then
  ok "website renders"
  check "website output includes the wordmark" has "$site/_site/papers/paper.html" "$wordmark_html"
  check "website output copies the wordmark file" test -s "$site/_site/papers/$wordmark_svg"
else
  not_ok "website renders"
  sed 's/^/    /' "$work/site.log"
fi

if ((failures > 0)); then
  printf '%d check(s) failed\n' "$failures"
  exit 1
fi
echo "All checks passed"
