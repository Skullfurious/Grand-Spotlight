local _, ns = ...

-- Tells Locale.lua and ThemeKit.lua where this addon keeps its namespace and language choice.
GrandSpotlight = GrandSpotlight or {}
ns.LocaleHost = GrandSpotlight
ns.LocaleStore = {
  get = function() return GrandSpotlightDB and GrandSpotlightDB.language end,
  set = function(code) if GrandSpotlightDB then GrandSpotlightDB.language = code end end,
}
