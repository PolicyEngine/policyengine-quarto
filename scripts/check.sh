#!/usr/bin/env bash
# Validate the wordmark assets, then render test documents in both paper
# formats with and without the wordmark, and in the base PDF and HTML formats
# with it, and check each title block and where the PDFs' fonts come from.
# Needs Quarto, XeLaTeX, LuaLaTeX, xmllint, rsvg-convert, Poppler and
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
pdf_lines_containing() { pdftotext "$1" - | grep -cF -- "$2" || true; }
# pdf_line_is FILE N TEXT: the Nth non-blank line of page 1's text, in
# Poppler's reading order, is TEXT.
pdf_line_is() {
  local line
  line="$(pdftotext -l 1 "$1" - | awk -v n="$2" 'NF && ++i == n { print }')" || return 1
  [[ "$line" == "$3" ]]
}
pdf_producer_is_luatex() { pdfinfo "$1" | grep '^Producer:.*LuaTeX' >/dev/null; }
# The vendored font files, by their path in `fonts/`.
vendored_fonts() { (cd "$root/_extensions/policyengine" && find fonts -name '*.ttf'); }
# fontspec_uses_fonts_copy LOG: the fonts that fontspec set up, as it logs them
# for TeX to open, are exactly the vendored files, each in the `fonts/` copy
# beside the document. Fontspec writes a file as `[path]` and a font found by
# name without brackets, so a named font fails too. The math font that
# Quarto's template sets up is left out.
fontspec_uses_fonts_copy() {
  local vendored logged
  vendored="$(vendored_fonts | sed 's/.*/[&]/' | sort)" || return 1
  logged="$(grep -oE '>(s\*\[[^]]*\])?"[^"]+"' "$1" |
    sed -E 's/^[^"]*"//; s#/[A-Z]+:.*$##; s/"$//' | sort -u |
    grep -vFx '[latinmodern-math.otf]')" || return 1
  if [[ -z "$vendored" || "$logged" != "$vendored" ]]; then
    printf '# %s fonts: %s\n' "${1##*/}" "$(tr '\n' ' ' <<<"$logged")"
    return 1
  fi
}
# pdf_fonts FILE lists each font a PDF uses, without its subset prefix, and
# whether the PDF embeds it: "Inter-Regular yes". Any error Poppler reports
# joins the list, because pdffonts can exit 0 on a font file it cannot read.
pdf_fonts() {
  pdffonts "$1" 2>&1 | awk '
    / Error/ { print; next }
    /^Syntax Warning/ { next }
    table { print $1, $(NF - 4) }
    /^---/ { table = 1 }' | sed -E 's/^[A-Z]{6}\+//'
}
# These two take a list that pdf_fonts printed.
fonts_embed() { grep -Fx -- "$2 yes" <<<"$1" >/dev/null; }
fonts_embed_only_vendored() {
  local vendored result=0
  vendored="$(vendored_fonts | sed -E 's#.*/(.*)\.ttf$#\1 yes#')" || return 1
  grep -vFx -- "$vendored" <<<"$1" >/dev/null || result=$?
  if [[ -z "$vendored" || -z "$1" || "$result" != 1 ]]; then
    printf '# fonts, and whether embedded: %s\n' "$(tr '\n' ',' <<<"$1")"
    return 1
  fi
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
# whole wordmark about 25%, so the check passes only below 0.1%; the control
# below shows the one-letter case fails on the installed ImageMagick. Each
# step fails closed: these run under `if`, where `set -e` is off.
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
  # Keep TeX's log, and keep each font path in it on one line.
  if (cd "$project" && max_print_line=10000 quarto render "$1/$stem.qmd" \
    -M keep-tex:true -M latex-clean:false) >"$log" 2>&1; then
    ok "$1 renders"
  else
    not_ok "$1 renders"
    sed 's/^/    /' "$log"
    return 1
  fi
}

wordmark_tex='\policyenginewordmark{PolicyEngine}{FEFF0050006F006C0069006300790045006E00670069006E0065}{policyengine-wordmark-assets/policyengine-wordmark.pdf}'
wordmark_svg='policyengine-wordmark-assets/policyengine-wordmark.svg'
wordmark_html="<img class=\"policyengine-wordmark\" src=\"$wordmark_svg\" alt=\"PolicyEngine\">"
theme_affiliation_tex='\color{policyenginemuted} PolicyEngine\par}'
affiliation_html='<span class="affiliation">PolicyEngine</span>'
kicker='Σ WORKING PAPER'

# pdf_font_checks NAME DIR: format-resources places a copy of the vendored
# fonts beside the document, fontspec takes every face from that copy rather
# than from an extension directory, and the PDF embeds those fonts and no
# others.
pdf_font_checks() {
  local d="$2" fonts
  fonts="$(pdf_fonts "$d/paper.pdf")" || fonts=""
  check "$1 fonts/ copy matches the vendored fonts" diff -r "$root/_extensions/policyengine/fonts" "$d/fonts"
  check "$1 PDF takes every font from the fonts/ copy" fontspec_uses_fonts_copy "$d/paper.log"
  check "$1 PDF embeds Inter" fonts_embed "$fonts" Inter-Regular
  check "$1 PDF embeds JetBrains Mono" fonts_embed "$fonts" JetBrainsMono-Regular
  check "$1 PDF embeds only the vendored fonts" fonts_embed_only_vendored "$fonts"
}

# Control: a PDF that names both fonts without embedding them. Poppler
# rebuilds the cross-reference table it lacks, with a warning.
cat >"$work/unembedded.pdf" <<'EOF'
%PDF-1.4
1 0 obj <</Type /Catalog /Pages 2 0 R>> endobj
2 0 obj <</Type /Pages /Kids [3 0 R] /Count 1>> endobj
3 0 obj <</Type /Page /Parent 2 0 R /MediaBox [0 0 9 9]
/Resources <</Font <</A 4 0 R /B 5 0 R>>>>>> endobj
4 0 obj <</Type /Font /Subtype /Type1 /BaseFont /Inter-Regular>> endobj
5 0 obj <</Type /Font /Subtype /Type1 /BaseFont /JetBrainsMono-Regular>> endobj
trailer <</Root 1 0 R>>
EOF
embedding_checks_reject_unembedded_fonts() {
  local fonts
  fonts="$(pdf_fonts "$work/unembedded.pdf")" || return 1
  [[ "$fonts" == $'Inter-Regular no\nJetBrainsMono-Regular no' ]] || return 1
  ! fonts_embed "$fonts" Inter-Regular && ! fonts_embed_only_vendored "$fonts" >/dev/null
}
check "the embedding checks fail when the fonts are not embedded" embedding_checks_reject_unembedded_fonts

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
  pdf_font_checks example "$d"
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
  check "no-affiliation PDF text starts with the wordmark's name" pdf_line_is "$d.pdf" 1 PolicyEngine
  check "no-affiliation PDF text puts the kicker second" pdf_line_is "$d.pdf" 2 "$kicker"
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
  check "same-name PDF text starts with the plain name" pdf_line_is "$d/paper.pdf" 1 "$name"
  check "same-name PDF text puts the kicker second" pdf_line_is "$d/paper.pdf" 2 "$kicker"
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

# Each format checks its own asset: a theme that turns off only the PDF
# asset keeps the wordmark in HTML.
theme_case pdf-asset-off "PDF asset off" '
  /^  wordmark-pdf:/ { print "  wordmark-pdf: false"; next }
  { print }'
if render pdf-asset-off; then
  d="$project/pdf-asset-off"
  check "pdf-asset-off fixture turns off the PDF asset" has "$d/paper.qmd" "  wordmark-pdf: false"
  check "pdf-asset-off PDF omits the wordmark" lacks "$d/paper.tex" "policyenginewordmark"
  check "pdf-asset-off PDF prints the theme byline" has "$d/paper.tex" "$theme_affiliation_tex"
  check "pdf-asset-off HTML includes the wordmark" has "$d/paper.html" "$wordmark_html"
  check "pdf-asset-off HTML omits the theme byline" lacks "$d/paper.html" "policyengine-affiliations"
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

# Smart quotes, dashes, TeX specials, a backslash (escaped in Markdown) and
# characters beyond the Basic Multilingual Plane in wordmark-alt reach the
# PDF's text and the HTML alt as characters, not as TeX spellings. The theme's
# affiliation is the same text, quotations included, so no byline prints.
read -r alt_yaml <<'EOF'
'"Policy" Engine -- R&D 50% #1 _x {g} $5 ~ ^ a\\b... 政策 𝔸'
EOF
read -r alt_text <<'EOF'
“Policy” Engine – R&D 50% #1 _x {g} $5 ~ ^ a\b… 政策 𝔸
EOF
read -r alt_tex <<'EOF'
\policyenginewordmark{“Policy” Engine – R\&D 50\% \#1 \_x \{g\} \$5 \string~ \string^ a\policyenginebackslash{}b… 政策 𝔸}{
EOF
read -r alt_html <<'EOF'
alt="“Policy” Engine – R&amp;D 50% #1 _x {g} $5 ~ ^ a\b… 政策 𝔸">
EOF
# alt_case NAME FORMATS writes a case whose theme map carries that text as
# both alt text and affiliation; FORMATS is the YAML under `format:`, with \n
# escapes.
alt_case() {
  {
    printf -- '---\ntitle: "Alt characters"\nauthor: Ada Example\n'
    ALT="$alt_yaml" awk '/^  (wordmark-alt|affiliation): PolicyEngine$/ { print "  " $1 " " ENVIRON["ALT"]; next } { print }' \
      "$root/_extensions/policyengine/theme-policyengine.yml"
    printf 'format:\n%b---\nBody.\n' "$2"
  } | case_document "$1"
}
alt_case alt-characters '  policyengine-paper-pdf: default\n  policyengine-paper-html: default\n'
if render alt-characters; then
  d="$project/alt-characters"
  check "alt-characters fixture sets the alt text" has "$d/paper.qmd" "  wordmark-alt: $alt_yaml"
  check "alt-characters fixture sets the affiliation" has "$d/paper.qmd" "  affiliation: $alt_yaml"
  check "alt-characters PDF alt key escapes only TeX specials" has "$d/paper.tex" "$alt_tex"
  check "alt-characters PDF text starts with the alt text" pdf_line_is "$d/paper.pdf" 1 "$alt_text"
  check "alt-characters PDF text puts the kicker second" pdf_line_is "$d/paper.pdf" 2 "$kicker"
  # A typeset byline would lack the CJK and astral glyphs, so match a part.
  check "alt-characters PDF text has the name once, with no byline" test "$(pdf_lines_containing "$d/paper.pdf" "Engine – R&D 50%")" = 1
  check "alt-characters HTML alt holds the same characters" has "$d/paper.html" "$alt_html"
  check "alt-characters HTML omits the theme byline" lacks "$d/paper.html" "policyengine-affiliations"
fi

# LuaLaTeX writes the same ActualText span with its own literal.
alt_case lualatex '  policyengine-paper-pdf:\n    pdf-engine: lualatex\n'
if render lualatex; then
  d="$project/lualatex"
  check "lualatex PDF comes from LuaTeX" pdf_producer_is_luatex "$d/paper.pdf"
  check "lualatex PDF text starts with the alt text" pdf_line_is "$d/paper.pdf" 1 "$alt_text"
  check "lualatex PDF text puts the kicker second" pdf_line_is "$d/paper.pdf" 2 "$kicker"
  check "lualatex PDF text names the alt text once" test "$(pdf_line_count "$d/paper.pdf" "$alt_text")" = 1
fi

# YAML 1.2 reads `no` and `off` as strings; they turn the wordmark off too.
for value in no off; do
  case_document "string-$value" <<EOF
---
title: "String $value"
author: Ada Example
wordmark: $value
format: policyengine-paper-html
---
Body.
EOF
  if render "string-$value"; then
    d="$project/string-$value"
    check "string-$value HTML omits the wordmark" lacks "$d/paper.html" 'class="policyengine-wordmark"'
    check "string-$value HTML prints the theme byline" has "$d/paper.html" "$affiliation_html"
  fi
done

# `wordmark: false` removes it from both formats and restores the byline. The
# document also sets the filter's derived keys, which the filter discards.
case_document opt-out <<'EOF'
---
title: "Opt out"
author: Ada Example
wordmark: false
policyengine-wordmark-show: true
policyengine-wordmark-shows-affiliation: true
policyengine-wordmark-alt-hex: FEFF0041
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

# The base extension's formats share the partials. Its PDF format must find
# the fonts in the `fonts/` copy beside the document, as the paper format does.
case_document base-pdf <<'EOF'
---
title: "Base PDF"
author: Ada Example
format:
  policyengine-pdf: default
---
Body.
EOF
if render base-pdf; then
  d="$project/base-pdf"
  check "base-pdf includes the wordmark" has "$d/paper.tex" "$wordmark_tex"
  check "base-pdf omits the theme byline" lacks "$d/paper.tex" "$theme_affiliation_tex"
  pdf_font_checks base-pdf "$d"
fi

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
