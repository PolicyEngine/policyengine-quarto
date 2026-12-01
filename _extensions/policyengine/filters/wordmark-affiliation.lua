-- The title block prints the theme's fallback affiliation when no author
-- lists one. With the wordmark shown, that byline repeats the wordmark only
-- when the two name the same organisation. Pandoc templates cannot compare
-- strings, so this filter sets policyengine-wordmark-shows-affiliation for
-- the partials when the affiliation equals the wordmark's text alternative.
local stringify = pandoc.utils.stringify

local function text(value)
  if value == nil then
    return ""
  end
  return stringify(value)
end

function Meta(meta)
  local wordmark = meta.wordmark
  if wordmark == nil or wordmark == false or text(wordmark) == "" then
    return nil
  end
  local theme = meta["policyengine-theme"]
  if theme == nil then
    return nil
  end
  local affiliation = text(theme.affiliation)
  if affiliation ~= "" and affiliation == text(theme["wordmark-alt"]) then
    meta["policyengine-wordmark-shows-affiliation"] = true
    return meta
  end
  return nil
end
