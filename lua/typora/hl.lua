-- Map a parsed Typora theme onto render-markdown's highlight groups.
-- Uses non-default nvim_set_hl so we win over render-markdown's defaults,
-- and re-applies on ColorScheme (where render-markdown resets its links).
local M = {}

local last
local last_bg

local function set(name, def)
  def.default = false
  -- Defensive: one malformed color must not abort the whole apply and leave
  -- the previous theme's heading images on screen (that silent half-switch was
  -- how a 3-digit hex in github.css broke :TyporaTheme entirely).
  pcall(vim.api.nvim_set_hl, 0, name, def)
end

-- Groups that make up the editor "canvas": the text background plus every
-- surface that should read as the same color (the centered column's
-- statuscolumn gutter, window separators, the ~ filler, and folke/zen-mode's
-- Twilight side panels). Painting them all one color is what makes the two
-- sides match instead of showing the colorscheme's gray.
local CANVAS_GROUPS = {
  'Normal', 'NormalNC', 'EndOfBuffer', 'NonText',
  'StatusColumn', 'WinSeparator', 'Twilight',
  -- The statuscolumn gutter REPLACES the number column, so its background is
  -- taken from LineNr (measured: the gutter turns yellow when LineNr is
  -- tagged, not red when StatusColumn is). oxocarbon paints LineNr #161616
  -- grey, which is why the left padding read as a different color than the
  -- (black) canvas while the right padding — plain Normal — matched. Paint the
  -- whole number-column family so both sides equal the canvas.
  'LineNr', 'LineNrAbove', 'LineNrBelow', 'CursorLineNr',
}

local function to_hex(v)
  if type(v) == 'number' then return ('#%06x'):format(v) end
  if type(v) == 'string' and v:match('^#%x%x%x%x%x%x$') then return v end
  return nil
end

local function is_dark(v)
  local hex = to_hex(v)
  if not hex then return false end
  local r, g, b = hex:match('#(%x%x)(%x%x)(%x%x)')
  return 0.299 * tonumber(r, 16) + 0.587 * tonumber(g, 16) + 0.114 * tonumber(b, 16) < 140
end

local function shade(v, delta)
  local hex = to_hex(v)
  if not hex then return nil end
  local r, g, b = hex:match('#(%x%x)(%x%x)(%x%x)')
  local function clamp(n) return math.max(0, math.min(255, n + delta)) end
  return ('#%02x%02x%02x'):format(clamp(tonumber(r, 16)), clamp(tonumber(g, 16)), clamp(tonumber(b, 16)))
end

-- Override only the background, preserving each group's existing fg/link so
-- we don't flatten the colorscheme's text colors.
local function set_bg(name, bg)
  local ok, cur = pcall(vim.api.nvim_get_hl, 0, { name = name })
  local def = (ok and cur) and vim.tbl_extend('keep', cur, {}) or {}
  def.bg = bg
  set(name, def)
end

function M.apply(theme, bg)
  last, last_bg = theme, bg
  local c = theme.colors

  -- background: explicit override (e.g. '#000000') wins, else the theme's own
  -- --bg-color. Pass bg=false to keep the colorscheme's Normal, but we STILL
  -- sync every other canvas surface to Normal's resolved bg — otherwise the
  -- statuscolumn gutter (LineNr) keeps the colorscheme's grey and reads as a
  -- separate color from the text area. canvas may legitimately be nil here
  -- (transparent Normal); set_bg then makes the gutter transparent to match.
  local canvas
  if bg == false then
    local ok, n = pcall(vim.api.nvim_get_hl, 0, { name = 'Normal' })
    canvas = (ok and n) and n.bg or nil
  else
    canvas = bg or c.bg
  end
  for _, g in ipairs(CANVAS_GROUPS) do set_bg(g, canvas) end
  local dark_canvas = canvas and is_dark(canvas) or (canvas == nil and vim.o.background ~= 'light')
  if canvas then
    set_bg('CursorLine', dark_canvas and shade(canvas, 12) or shade(canvas, -12))
    set_bg('Visual', dark_canvas and '#33415c' or '#cce5ff')
  end
  -- Body text color: headings are images (theme-colored) but plain markdown
  -- text uses Normal's fg. A light theme on a white canvas needs dark text or
  -- the paragraphs wash out (github's #333 text was rendering as the
  -- colorscheme's light gray on white). Preserve each group's other attrs.
  if c.text then
    for _, g in ipairs({ 'Normal', 'NormalNC' }) do
      local ok, cur = pcall(vim.api.nvim_get_hl, 0, { name = g })
      local def = (ok and cur) and vim.tbl_extend('keep', cur, {}) or {}
      def.fg = c.text
      set(g, def)
    end
  end
  -- The right-margin filler is a real split, so Neovim draws a WinSeparator
  -- ('│') at the panel's right edge — but the left edge (statuscolumn gutter)
  -- has none, so the panel looks asymmetric. Blend the separator's foreground
  -- into the canvas so the column reads as one seamless centered panel.
  if canvas then
    local ok, ws = pcall(vim.api.nvim_get_hl, 0, { name = 'WinSeparator' })
    local def = (ok and ws) and vim.tbl_extend('keep', ws, {}) or {}
    def.fg = canvas
    def.bg = canvas
    set('WinSeparator', def)
  end

  for lvl = 1, 6 do
    set('RenderMarkdownH' .. lvl, { fg = theme.headings[lvl].color })
    -- headings are rendered as images; kill the background band
    set('RenderMarkdownH' .. lvl .. 'Bg', { fg = 'NONE', bg = 'NONE' })
  end

  local block_bg = c.block_bg or (canvas and (dark_canvas and shade(canvas, 10) or shade(canvas, -10)) or nil)
  local primary = c.primary or (dark_canvas and '#7aa2f7' or '#0969da')
  local marker = c.marker or (dark_canvas and '#7d8a9f' or '#6e7781')
  local code_fg = c.code_fg or primary

  set('RenderMarkdownLink', { fg = primary })
  set('RenderMarkdownWikiLink', { fg = primary })
  set('RenderMarkdownCode', { bg = block_bg })
  set('RenderMarkdownCodeInline', { fg = code_fg, bg = block_bg })
  set('RenderMarkdownCodeInfo', { fg = marker })
  set('RenderMarkdownQuote', { fg = primary })
  for lvl = 1, 6 do
    set('RenderMarkdownQuote' .. lvl, { fg = primary })
  end
  set('RenderMarkdownBullet', { fg = marker })
  set('RenderMarkdownDash', { fg = c.hr })
  set('RenderMarkdownUnchecked', { fg = marker })
  set('RenderMarkdownChecked', { fg = primary })
  set('RenderMarkdownTableHead', { fg = primary })
  set('RenderMarkdownTableRow', { fg = marker })

  local hl_bg = c.highlight or (dark_canvas and '#4a4320' or '#fff3a8')
  local hl_fg = is_dark(hl_bg) and '#f0f0f0' or '#1f2328'
  set('RenderMarkdownInlineHighlight', { fg = hl_fg, bg = hl_bg })
end

function M.last()
  return last
end

vim.api.nvim_create_autocmd('ColorScheme', {
  group = vim.api.nvim_create_augroup('TyporaHl', { clear = true }),
  -- synchronous: typora.setup() registers this after render-markdown's own
  -- ColorScheme autocmd, so ours runs later and wins.
  callback = function()
    -- pass the remembered bg too: calling apply(last) alone would drop the
    -- user's `background` override and fall back to the theme's --bg-color.
    if last then M.apply(last, last_bg) end
  end,
})

return M
