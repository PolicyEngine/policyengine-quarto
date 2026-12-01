-- Derives the title block's wordmark variables. Pandoc templates cannot
-- compare strings or read a value's type, so the partials test these instead:
--   policyengine-wordmark-show: `wordmark` is on and the theme names this
--     format's asset. A theme map without the asset keys (such as one copied
--     from version 1.0.0) renders without the wordmark instead of failing.
--   policyengine-wordmark-alt-text: wordmark-alt as plain text, for the PDF's
--     alt key and ActualText. HTML gets it already escaped for an attribute,
--     because pandoc leaves a straight double quote unescaped in text.
--   policyengine-wordmark-shows-affiliation: the theme's fallback affiliation
--     is plain text equal to wordmark-alt, so the wordmark already names it
--     and the partials skip that byline. A linked or formatted affiliation
--     keeps its byline.
local stringify = pandoc.utils.stringify

local derived = {
  "policyengine-wordmark-show",
  "policyengine-wordmark-alt-text",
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

local function plain(value)
  if type(value) == "string" then
    return true
  end
  if type(value) ~= "table" then
    return false
  end
  for _, inline in ipairs(value) do
    if inline.t ~= "Str" and inline.t ~= "Space" then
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
  local asset = FORMAT:match("latex") and "wordmark-pdf" or "wordmark-svg"
  if enabled(meta.wordmark) and type(theme) == "table"
      and text(theme[asset]) ~= "" then
    local alt = text(theme["wordmark-alt"])
    meta["policyengine-wordmark-show"] = true
    if FORMAT:match("html") then
      meta["policyengine-wordmark-alt-text"] =
        pandoc.MetaInlines({ pandoc.RawInline("html", attribute(alt)) })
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
