#!/usr/bin/env bash
# Validate the wordmark assets, then render test documents in both paper
# formats, and the base HTML format, with and without the wordmark, and check
# each title block. Needs Quarto, XeLaTeX, xmllint, rsvg-convert, Poppler and
# ImageMagick 6 or 7.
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
pdf_line_count() { pdftotext "$1" - | grep -cFx -- "$2" || true; }
# The first non-blank line of page 1's text, in Poppler's reading order.
pdf_starts_with() {
  local first
  first="$(pdftotext -l 1 "$1" - | awk 'NF { print; exit }')" || return 1
  [[ "$first" == "$2" ]]
}
html_wordmark_heads_block() {
  awk '/class="policyengine-wordmark"/ && !w { w = NR }
       /class="policyengine-kicker"/ && !k { k = NR }
       END { exit !(w && k && w < k) }' "$1"
}

# The SVG assets must parse as XML; rsvg-convert and browsers reject a
# comment that contains a double hyphen.
svgs=()
while IFS= read -r svg; do svgs+=("$svg"); done \
  < <(find "$root/_extensions" -type f -name '*.svg' | sort)
check "the extensions ship SVG assets" test "${#svgs[@]}" -gt 0
for svg in ${svgs[@]+"${svgs[@]}"}; do
  check "${svg#"$root/"} parses as XML" xmllint --noout "$svg"
done

# The committed PDF must still be the conversion of the SVG. Rebuild it and
# rasterize both PDFs at 96 dpi with the same pdftoppm, so antialiasing
# matches and any difference is content, then count the pixels whose largest
# channel difference exceeds 2%. The count is computed explicitly because
# `compare -metric AE` reports a weighted figure, not a pixel count, in
# ImageMagick 7.1.2. A fresh conversion with the same librsvg matches to the
# pixel. Recolouring one letter (#2C7A7B to #319795) changes about 0.7% of
# the 206,172 pixels, the bands' fill-opacity 0.3 to 0.4 about 8%, and the
# whole wordmark about 25%, so the bar is 0.1%; the control below shows the
# one-letter case fails on the installed ImageMagick. Each step fails closed:
# these run under `if`, where `set -e` is off.
if command -v magick >/dev/null; then im=(magick); else im=(convert); fi
differing_pixels() {
  "${im[@]}" "$1" "$2" -compose difference -composite -separate \
    -evaluate-sequence max -threshold 2% -format '%[fx:round(mean*w*h)]' info:
}
# Prints "<differing> <total>" for a PDF against a fresh conversion of an SVG.
pixels_off() {
  local pdf="$1" svg="$2" tag="$3" file pages size first_size="" dimensions
  local width height differing
  rsvg-convert --format=pdf --output="$work/$tag.pdf" "$svg" || return 1
  for file in "$pdf" "$work/$tag.pdf"; do
    # pdftoppm -singlefile rasterizes page 1 only, so each file needs one.
    pages="$(pdfinfo "$file" | sed -n 's/^Pages: *//p')" || return 1
    size="$(pdfinfo "$file" | sed -n 's/^Page size: *//p')" || return 1
    if [[ "$pages" != 1 || -z "$size" ]]; then
      printf '# %s: %s pages, size %s\n' "$file" "${pages:-?}" "${size:-?}" >&2
      return 1
    fi
    if [[ -n "$first_size" && "$size" != "$first_size" ]]; then
      printf '# page size: %s, rebuilt %s\n' "$first_size" "$size" >&2
      return 1
    fi
    first_size="$size"
  done
  pdftoppm -singlefile -png -r 96 "$pdf" "$work/$tag-a" || return 1
  pdftoppm -singlefile -png -r 96 "$work/$tag.pdf" "$work/$tag-b" || return 1
  dimensions="$(identify -format '%w %h' "$work/$tag-a.png")" || return 1
  read -r width height <<<"$dimensions" || return 1
  differing="$(differing_pixels "$work/$tag-a.png" "$work/$tag-b.png")" || return 1
  if [[ ! "$differing" =~ ^[0-9]+$ ]] || ((width * height == 0)); then
    printf '# unexpected pixel count: %s\n' "$differing" >&2
    return 1
  fi
  printf '%s %s\n' "$differing" "$((width * height))"
}
pdf_matches_svg() {
  local out differing total
  out="$(pixels_off "$assets/policyengine-wordmark.pdf" \
    "$assets/policyengine-wordmark.svg" fresh)" || return 1
  read -r differing total <<<"$out"
  printf '# %s of %s pixels differ from a fresh conversion\n' "$differing" "$total"
  ((differing * 1000 < total))
}
check "policyengine-wordmark.pdf matches a fresh conversion of the SVG" pdf_matches_svg
# Control: recolour the I and compare it with the committed PDF.
drift_check_catches_one_letter() {
  local svg="$work/recoloured.svg" out differing total
  sed '/M273\.463 88\.0012V1\.48316H289\.468/s/#2C7A7B/#319795/' \
    "$assets/policyengine-wordmark.svg" >"$svg" || return 1
  if cmp -s "$svg" "$assets/policyengine-wordmark.svg"; then
    printf '# the control recoloured nothing\n'
    return 1
  fi
  out="$(pixels_off "$assets/policyengine-wordmark.pdf" "$svg" recoloured)" || return 1
  read -r differing total <<<"$out"
  printf '# %s of %s pixels differ after recolouring one letter\n' "$differing" "$total"
  ((differing * 1000 >= total))
}
check "the drift check fails when one letter is recoloured" drift_check_catches_one_letter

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

wordmark_tex='\policyenginewordmark{PolicyEngine}{policyengine-wordmark-assets/policyengine-wordmark.pdf}'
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
  check "no-affiliation PDF text starts with the wordmark's name" pdf_starts_with "$d.pdf" PolicyEngine
  check "no-affiliation PDF text names PolicyEngine once" test "$(pdf_line_count "$d.pdf" PolicyEngine)" = 1
  check "no-affiliation PDF omits the theme byline" lacks "$d.tex" "$theme_affiliation_tex"
  check "no-affiliation HTML includes the wordmark" has "$d.html" "$wordmark_html"
  check "no-affiliation HTML wordmark precedes the kicker" html_wordmark_heads_block "$d.html"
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

# theme_case NAME TITLE AWK_PROGRAM writes a case whose document carries the
# shipped theme map rewritten by AWK_PROGRAM.
theme_case() {
  {
    printf -- '---\ntitle: "%s"\nauthor: Ada Example\n' "$2"
    awk "$3" "$root/_extensions/policyengine/theme-policyengine.yml"
    printf 'format:\n  policyengine-paper-pdf: default\n  policyengine-paper-html: default\n---\nBody.\n'
  } | case_document "$1"
}

# A theme whose plain-text affiliation equals its wordmark-alt is named by the
# wordmark, so the byline goes. The name carries characters that LaTeX
# escapes, so the PDF's ActualText must come out as the plain name.
name='R&D 100% Policy_Lab #1 España'
theme_case same-name "Same name" '
  /^  affiliation: PolicyEngine$/ { print "  affiliation: \"'"$name"'\""; next }
  /^  wordmark-alt: PolicyEngine$/ { print "  wordmark-alt: \"'"$name"'\""; next }
  { print }'
if render same-name; then
  d="$project/same-name"
  check "same-name fixture sets both values" test "$(grep -cF "\"$name\"" "$d/paper.qmd")" = 2
  check "same-name PDF text starts with the plain name" pdf_starts_with "$d/paper.pdf" "$name"
  check "same-name PDF text omits the theme byline" test "$(pdf_line_count "$d/paper.pdf" "$name")" = 1
  check "same-name HTML alt is the escaped name" has "$d/paper.html" 'alt="R&amp;D 100% Policy_Lab #1 España"'
  check "same-name HTML omits the theme byline" lacks "$d/paper.html" "policyengine-affiliations"
fi

# A theme map without the wordmark's assets, such as one copied from version
# 1.0.0, renders without the wordmark and keeps its byline. The case blanks
# the keys rather than dropping them, because Quarto 1.11 would fill dropped
# keys from the extension's map.
theme_case no-assets "No assets" '
  /^  wordmark-(svg|pdf):/ { sub(/:.*/, ": \"\""); print; next }
  { print }'
if render no-assets; then
  d="$project/no-assets"
  check "no-assets fixture blanks both asset keys" test "$(grep -cE '^  wordmark-(svg|pdf): ""$' "$d/paper.qmd")" = 2
  check "no-assets PDF omits the wordmark" lacks "$d/paper.tex" "policyenginewordmark"
  check "no-assets PDF prints the theme byline" has "$d/paper.tex" "$theme_affiliation_tex"
  check "no-assets HTML omits the wordmark" lacks "$d/paper.html" 'class="policyengine-wordmark"'
  check "no-assets HTML prints the theme byline" has "$d/paper.html" "$affiliation_html"
fi

# A linked theme affiliation keeps its byline, and its link, beside the
# wordmark. HTML is enough: the filter is the same for both formats.
{
  printf -- '---\ntitle: "Linked"\nauthor: Ada Example\n'
  awk '/^  affiliation: PolicyEngine$/ { print "  affiliation: \"[PolicyEngine](https://policyengine.org)\""; next } { print }' \
    "$root/_extensions/policyengine/theme-policyengine.yml"
  printf 'format: policyengine-paper-html\n---\nBody.\n'
} | case_document linked
if render linked; then
  d="$project/linked"
  check "linked HTML includes the wordmark" has "$d/paper.html" "$wordmark_html"
  check "linked HTML keeps the linked byline" has "$d/paper.html" '<span class="affiliation"><a href="https://policyengine.org">PolicyEngine</a></span>'
fi

# Backslash-escaped straight quotes in wordmark-alt stay straight, and the
# alt attribute escapes them instead of ending early.
{
  printf -- '---\ntitle: "Quoted alt"\nauthor: Ada Example\n'
  awk '/^  wordmark-alt: PolicyEngine$/ { print "  wordmark-alt: '"'"'Policy \\\"Engine\\\" & Co'"'"'"; next } { print }' \
    "$root/_extensions/policyengine/theme-policyengine.yml"
  printf 'format: policyengine-paper-html\n---\nBody.\n'
} | case_document quoted-alt
if render quoted-alt; then
  d="$project/quoted-alt"
  check "quoted-alt fixture escapes the quotes" has "$d/paper.qmd" "wordmark-alt: 'Policy \\\"Engine\\\" & Co'"
  check "quoted-alt HTML alt escapes the quotes" has "$d/paper.html" 'alt="Policy &quot;Engine&quot; &amp; Co">'
fi

# YAML 1.2 reads `no` as a string; it turns the wordmark off too.
case_document string-off <<'EOF'
---
title: "String off"
author: Ada Example
wordmark: no
format: policyengine-paper-html
---
Body.
EOF
if render string-off; then
  d="$project/string-off"
  check "string-off HTML omits the wordmark" lacks "$d/paper.html" 'class="policyengine-wordmark"'
  check "string-off HTML prints the theme byline" has "$d/paper.html" "$affiliation_html"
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
  check "base-html omits the theme byline" lacks "$project/base-html/paper.html" "policyengine-affiliations"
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
