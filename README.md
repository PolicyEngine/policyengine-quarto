# policyengine-quarto

Quarto formats for PolicyEngine working papers, with local static fonts for
hermetic PDF and HTML rendering.

```sh
quarto add PolicyEngine/policyengine-quarto
```

Use `policyengine-paper-pdf` and `policyengine-paper-html` in the document
`format` block.

Metadata:

- `wordmark`: the PolicyEngine wordmark heads the PDF and HTML title blocks;
  defaults to `true`. Set `wordmark: false` (or `no`, `off`) to omit it from a
  document, or set it under one format to omit it there only. When the
  document's front matter lists no affiliation, under an author or in
  `affiliations`, the title block falls back to the theme's affiliation
  (`policyengine-theme.affiliation`, "PolicyEngine"). The wordmark replaces
  that byline only when the affiliation is plain text equal to the wordmark's
  text alternative (`policyengine-theme.wordmark-alt`), so a theme with
  another affiliation, or a linked one, keeps its byline. Author affiliations
  print by name, whatever the wordmark setting. The theme's
  `wordmark-svg` and `wordmark-pdf` keys name the image for HTML and PDF.
- `kicker`: short register line above the title; defaults to `WORKING PAPER`.
- `revision`: revision number shown with the ISO document date.
- `status`: Markdown body for the status banner; the format supplies its label.
- `theme`: PolicyEngine is the sole v1 theme and is already selected. Leave
  Quarto's HTML `theme` override unset; shared values live in
  `theme-policyengine.yml` so a future format can reuse the partials.

See `example/paper.qmd` for a minimal two-format paper.

Rendering copies `policyengine-wordmark-assets/` beside the document for both
formats and `fonts/` for PDF; the PDF formats load Inter and JetBrains Mono
from that `fonts/` copy. Quarto merges each into an existing directory of
that name, replacing files that share a name, and stops if a plain file has
the name, so treat both names as reserved. Projects with an output directory
also copy the linked SVG into the corresponding asset directory beside each
HTML page. Add these generated directories to `.gitignore`.

The PDF title block passes an `alt` key to `\includegraphics`, which graphicx
has accepted since the LaTeX release of November 2021; TeX Live 2022 and later
include it. In an untagged PDF from XeLaTeX (the formats' engine) or
LuaLaTeX, the wordmark also carries its name as ActualText. Extractors that
honour ActualText, such as Poppler's `pdftotext` and MuPDF, read
"PolicyEngine" as the title block's first line; others, such as pypdf, skip
the wordmark. In a tagged PDF, such as one rendered with
`pdf-standard: ua-2`, the figure's `/Alt` holds the name instead.

## Development

`scripts/check.sh` validates the SVG assets and checks that the committed PDF
wordmark still matches the SVG: at 96 dpi, fewer than 0.1% of pixels may differ
by more than 2% in any colour channel (a smaller change in colour passes), and
a control confirms that recolouring one letter fails. It then renders both
paper formats with and without the wordmark, and the base PDF and HTML formats
with it, and checks each title block: the wordmark's place and text, the byline
rules, special characters in the alt text, a LuaLaTeX render, the opt-outs,
embedded HTML and a website project. For the example and the base PDF, it also
checks that the fonts load from the `fonts/` copy and that the PDF embeds only
Inter and JetBrains Mono. It needs Quarto, XeLaTeX, LuaLaTeX, xmllint,
rsvg-convert, Poppler utilities and ImageMagick 6 or 7. CI runs it on
pull requests and on pushes to main.

The PDF wordmark is a vector conversion of
`_extensions/policyengine/assets/policyengine-wordmark-assets/policyengine-wordmark.svg`, committed so
rendering needs no conversion step. After editing the SVG, run
`scripts/build-wordmark-pdf.sh` and commit both files.

## License

Code in this repository is released under the [MIT License](LICENSE). Original text and figures are released under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) with attribution to PolicyEngine. Third-party data and materials keep their own terms.
