-- Derives the title block's wordmark variables. Pandoc templates cannot
-- compare strings or read a value's type, so the partials test these instead:
--   policyengine-wordmark-show: `wordmark` is on and the theme names this
--     format's asset. A theme map without the asset keys renders without the
--     wordmark instead of failing; under Quarto 1.9, which replaces the
--     extension's theme map with a document's own, a map copied from version
--     1.0.0 is one.
--   policyengine-wordmark-alt-text: wordmark-alt as plain text, escaped for
--     the output format. HTML gets it escaped for an attribute, because
--     pandoc leaves a straight double quote unescaped in text. LaTeX gets it
--     as raw TeX with only the special characters escaped, so curly quotes,
--     dashes and ellipses reach the PDF's alt as characters rather than as
--     pandoc's TeX spellings (``, ---, \ldots).
--   policyengine-wordmark-alt-hex: for LaTeX, wordmark-alt as a UTF-16BE hex
--     string with a byte-order mark, which the PDF's ActualText takes as is.
--   policyengine-wordmark-shows-affiliation: the theme's fallback affiliation
--     is plain text equal to wordmark-alt, so the wordmark already names it
--     and the partials skip that byline. A linked or formatted affiliation
--     keeps its byline.
local stringify = pandoc.utils.stringify

local derived = {
  "policyengine-wordmark-show",
  "policyengine-wordmark-alt-text",
  "policyengine-wordmark-alt-hex",
  "policyengine-wordmark-shows-affiliation",
}

local function text(value)
  if value == nil then
    return ""
  end
  return stringify(value)
end

local function attribute(value)
  return (value:gsub("[&<>\"']", {
    ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;",
    ['"'] = "&quot;", ["'"] = "&#39;",
  }))
end

-- The alt text is never typeset: it reaches graphicx's `alt` key, which
-- tagging turns into the figure's /Alt. `\string` keeps `~` and `^` as
-- characters, and \policyenginebackslash (before-title.tex) is a plain
-- backslash.
local function latex(value)
  return (value:gsub("[\\{}%%#&$_~^]", {
    ["\\"] = "\\policyenginebackslash{}",
    ["{"] = "\\{", ["}"] = "\\}", ["%"] = "\\%", ["#"] = "\\#",
    ["&"] = "\\&", ["$"] = "\\$", ["_"] = "\\_",
    ["~"] = "\\string~", ["^"] = "\\string^",
  }))
end

local function utf16_hex(value)
  local parts = { "FEFF" }
  for _, code in utf8.codes(value) do
    if code < 0x10000 then
      parts[#parts + 1] = string.format("%04X", code)
    else
      code = code - 0x10000
      parts[#parts + 1] = string.format("%04X%04X",
        0xD800 + (code >> 10), 0xDC00 + (code & 0x3FF))
    end
  end
  return table.concat(parts)
end

-- YAML 1.2 reads `no` and `off` as strings; treat them as false.
local off = { ["false"] = true, ["no"] = true, ["off"] = true, ["0"] = true }

local function enabled(value)
  if value == nil or value == false then
    return false
  end
  if value == true then
    return true
  end
  local s = text(value):lower()
  return s ~= "" and not off[s]
end

-- Plain text: a string, or inlines that are words, spaces, line breaks
-- within a paragraph, and quotations of those.
local function plain(value)
  if type(value) == "string" then
    return true
  end
  if type(value) ~= "table" then
    return false
  end
  for _, inline in ipairs(value) do
    local t = inline.t
    if t == "Quoted" then
      if not plain(inline.content) then
        return false
      end
    elseif t ~= "Str" and t ~= "Space" and t ~= "SoftBreak" then
      return false
    end
  end
  return true
end

function Meta(meta)
  -- Only this filter sets these; a document's own values are dropped.
  for _, key in ipairs(derived) do
    meta[key] = nil
  end
  local theme = meta["policyengine-theme"]
  local is_latex = FORMAT:match("latex") ~= nil
  local asset = is_latex and "wordmark-pdf" or "wordmark-svg"
  if enabled(meta.wordmark) and type(theme) == "table"
      and enabled(theme[asset]) then
    local alt = text(theme["wordmark-alt"])
    meta["policyengine-wordmark-show"] = true
    if FORMAT:match("html") then
      meta["policyengine-wordmark-alt-text"] =
        pandoc.MetaInlines({ pandoc.RawInline("html", attribute(alt)) })
    elseif is_latex then
      meta["policyengine-wordmark-alt-text"] =
        pandoc.MetaInlines({ pandoc.RawInline("latex", latex(alt)) })
      if alt ~= "" then
        meta["policyengine-wordmark-alt-hex"] =
          pandoc.MetaInlines({ pandoc.RawInline("latex", utf16_hex(alt)) })
      end
    else
      meta["policyengine-wordmark-alt-text"] = alt
    end
    local affiliation = theme.affiliation
    if alt ~= "" and plain(affiliation) and text(affiliation) == alt then
      meta["policyengine-wordmark-shows-affiliation"] = true
    end
  end
  return meta
end
