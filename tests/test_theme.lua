local theme = require('typora.theme')

-- list
local names = theme.list()
local has = {}
for _, n in ipairs(names) do has[n] = true end
T_assert(has['lapis-dark'], 'list contains lapis-dark')
T_assert(has['lapis'], 'list contains lapis')

-- lapis-dark: cascade of lapis.css + overrides
local t = theme.load('lapis-dark')
T_assert(t ~= nil, 'load lapis-dark returns a theme')
if t then
  T_assert(t.colors.primary == '#8393ad', 'primary = #8393ad, got ' .. tostring(t.colors.primary))
  T_assert(t.colors.text == '#e4e4e4', 'text alpha-stripped = #e4e4e4, got ' .. tostring(t.colors.text))
  T_assert(t.colors.bg == '#1e222a', 'bg = #1e222a')
  T_assert(t.colors.block_bg == '#080e1d', 'block_bg = #080e1d')
  T_assert(t.colors.quote_bg == '#2a2f3b', 'quote_bg = #2a2f3b (dark override)')
  T_assert(t.colors.marker == '#7d8a9f', 'marker = #7d8a9f')
  T_assert(t.colors.highlight == '#ffffb5', 'highlight alpha-stripped = #ffffb5')
  T_assert(t.colors.header_span == '#47556d', 'header_span = #47556d')
  T_assert(t.colors.code_fg == '#abbad4', 'code_fg = #abbad4')
  T_assert(t.max_width_px == 950, 'max_width_px = 950')

  T_assert(t.headings[1].px == 32, 'h1 2rem -> 32px')
  T_assert(t.headings[1].align == 'center', 'h1 centered')
  T_assert(t.headings[1].color == '#8393ad', 'h1 primary color')
  T_assert(t.headings[1].font == 'Noto Serif CJK SC', 'h1 font mapped, got ' .. tostring(t.headings[1].font))
  T_assert(t.headings[2].px == 24, 'h2 1.5rem -> 24px')
  T_assert(t.headings[2].bg == '#47556d', 'h2 pill bg = header_span')
  T_assert(t.headings[2].color == '#e4e4e4', 'h2 text = text-color (dark override)')
  T_assert(t.headings[3].px == 22, 'h3 1.4rem -> 22px (rounded)')
  T_assert(t.headings[6].px == 18, 'h6 1.1rem -> 18px')
  T_assert(t.headings[4].bg == nil, 'h1/h3+ have no pill bg')
end

-- other themes must parse without error (different structures)
for _, name in ipairs({ 'night', 'github', 'whitey', 'newsprint', 'pixyll' }) do
  local ok, other = pcall(theme.load, name)
  T_assert(ok and type(other) == 'table' and other.colors ~= nil, name .. ' parses')
end

-- night uses bare 'h1' selectors with different sizes -> proves font-size parsing
local night = theme.load('night')
T_assert(night.headings[1].px == 40, 'night h1 2.5rem -> 40px, got ' .. tostring(night.headings[1].px))

-- unknown theme
local bad, err = theme.load('definitely-not-a-theme')
T_assert(bad == nil and err ~= nil, 'unknown theme -> nil, err')

-- themes_dir() returns a non-empty string
T_assert(type(theme.themes_dir()) == 'string' and theme.themes_dir() ~= '', 'themes_dir() returns path')

T_done()
