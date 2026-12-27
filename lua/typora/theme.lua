-- Parse Typora CSS themes into a normalized table.
-- Targeted regex parsing (not a full CSS engine): :root vars, @import
-- chains, #write heading rules, #write max-width, hr color.
local M = {}

local function default_themes_dir()
  local candidates = {
    vim.fn.expand('~/.config/Typora/themes'),
    vim.fn.expand('~/Library/Application Support/abnerworks.Typora/themes'),
  }
  for _, dir in ipairs(candidates) do
    if vim.fn.isdirectory(dir) == 1 then return dir end
  end
  return candidates[1]
end

local THEMES_DIR = default_themes_dir()
local REM_BASE = 16
local DEFAULT_PX = { 32, 24, 22, 19, 18, 18 }

function M.configure(c)
  if c and c.themes_dir and c.themes_dir ~= '' then
    THEMES_DIR = vim.fn.expand(c.themes_dir)
  end
end

function M.themes_dir()
  return THEMES_DIR
end

local function read(path)
  local f = io.open(path, 'rb')
  if not f then return nil end
  local s = f:read('*a')
  f:close()
  return s
end

local function strip_comments(s)
  return (s:gsub('/%*.-%*/', ''))
end

-- Remove @media blocks (balanced braces) so print-only overrides don't leak.
local function strip_media(s)
  local out, i = {}, 1
  while true do
    local at = s:find('@media', i, true)
    if not at then
      out[#out + 1] = s:sub(i)
      break
    end
    out[#out + 1] = s:sub(i, at - 1)
    local open = s:find('{', at, true)
    if not open then
      i = at + 6
    else
      local depth, k = 0, open
      repeat
        local c = s:sub(k, k)
        if c == '{' then
          depth = depth + 1
        elseif c == '}' then
          depth = depth - 1
        end
        k = k + 1
      until depth == 0
      i = k
    end
  end
  return table.concat(out)
end

local NAMED = {
  white = '#ffffff', black = '#000000', red = '#ff0000', green = '#008000',
  blue = '#0000ff', yellow = '#ffff00', gray = '#808080', grey = '#808080',
  orange = '#ffa500', purple = '#800080', silver = '#c0c0c0',
}

local function norm_hex(v)
  if not v then return nil end
  v = v:match('^%s*(.-)%s*$')
  local named = NAMED[v:lower()]
  if named then return named end
  local r, g, b = v:match('rgb%((%d+)%s*,?%s+(%d+)%s*,?%s+(%d+)%)')
  if r then
    return ('#%02x%02x%02x'):format(tonumber(r), tonumber(g), tonumber(b))
  end
  local h = v:match('^#(%x+)$')
  if not h then return nil end
  if #h == 3 then
    h = h:gsub('(%x)', '%1%1') -- #777 -> #777777 (duplicate each hex digit)
  elseif #h == 8 then
    h = h:sub(1, 6) -- strip alpha
  elseif #h ~= 6 then
    return nil
  end
  return '#' .. h:lower()
end

-- Resolve var(--x) references against the vars map (bounded passes).
-- Relative luminance of a #rrggbb color (for dark/light decisions).
local function is_dark(hex)
  if not hex then return false end
  local r, g, b = hex:match('#(%x%x)(%x%x)(%x%x)')
  if not r then return false end
  return 0.299 * tonumber(r, 16) + 0.587 * tonumber(g, 16) + 0.114 * tonumber(b, 16) < 140
end

local function resolve(value, vars)
  if not value then return nil end
  for _ = 1, 5 do
    local next_v = value:gsub('var%((%-%-[%w-]+)%)', function(name)
      return vars[name] or ''
    end)
    if next_v == value then break end
    value = next_v
  end
  return value
end

-- Is a font family actually installed? fc-match echoes the requested family
-- back when it resolves it, and substitutes a default otherwise.
local font_cache = {}
local function font_available(fam)
  if font_cache[fam] ~= nil then return font_cache[fam] end
  local ok, res = pcall(vim.fn.system, { 'fc-match', '-f', '%{family}', fam })
  local hit = ok and vim.v.shell_error == 0
    and res:lower():find(fam:lower():match('^[^%s,]+') or fam:lower(), 1, true) ~= nil
  font_cache[fam] = hit
  return hit
end

-- Lua patterns have no '|' alternation, so serif detection is a substring list.
local SERIF_HINTS = {
  'serif', 'times', 'palatino', 'georgia', 'garamond', 'song', 'ming', 'kai',
  'noto serif', 'source han', 'merriweather', 'vollkorn', 'playfair', 'pt serif',
}
local SANS_DEFAULT, SERIF_DEFAULT = 'Cantarell', 'Noto Serif CJK SC'

local function looks_serif(family)
  local low = family:lower()
  for _, h in ipairs(SERIF_HINTS) do
    if low:find(h, 1, true) then return true end
  end
  return false
end

-- Resolve a CSS font-family stack to a single installed family. Typora bundles
-- web fonts (woff2) that fontconfig cannot see, so an unavailable first choice
-- must fall back by the stack's generic class (serif vs sans) rather than to
-- whatever DejaVu fontconfig picks.
local function map_font(family)
  if not family then return nil end
  local is_serif = looks_serif(family)
  for part in family:gmatch('[^,]+') do
    local f = part:gsub('["\']', ''):gsub('%s+$', ''):gsub('^%s+', '')
    local low = f:lower()
    if low == 'sans-serif' then return SANS_DEFAULT end
    if low == 'serif' then return SERIF_DEFAULT end
    if low:find('sourcehan', 1, true) or low:find('source han', 1, true) then return SERIF_DEFAULT end
    if low:find('cantarell', 1, true) then return SANS_DEFAULT end
    if low:find('jetbrains', 1, true) then return 'JetBrains Mono' end
    if f ~= '' and font_available(f) then return f end
  end
  return is_serif and SERIF_DEFAULT or SANS_DEFAULT
end

-- Load raw CSS text for a theme, following @import (depth-first, cycle-safe).
local function load_css(path, visited)
  visited = visited or {}
  if visited[path] then return '' end
  visited[path] = true
  local raw = read(path)
  if not raw then return nil end
  raw = strip_comments(raw)
  local parts = {}
  for imp in raw:gmatch('@import%s+["\']([^"\']+)["\']') do
    local imported = load_css(vim.fn.fnamemodify(vim.fn.fnamemodify(path, ':h') .. '/' .. imp, ':p'), visited)
    if imported then parts[#parts + 1] = imported end
  end
  raw = raw:gsub('@import%s+["\'][^"\']+["\']%s*;?', '')
  parts[#parts + 1] = raw
  return table.concat(parts, '\n')
end

-- Iterate "selector { body }" blocks in document order.
local function each_block(css, fn)
  for sel, body in css:gmatch('([^{@}]+){([^{}]*)}') do
    fn((sel:match('^%s*(.-)%s*$')), body)
  end
end

function M.list()
  local out = {}
  for _, p in ipairs(vim.fn.glob(THEMES_DIR .. '/*.css', false, true)) do
    out[#out + 1] = vim.fn.fnamemodify(p, ':t:r')
  end
  table.sort(out)
  return out
end

function M.load(name)
  local path = THEMES_DIR .. '/' .. name .. '.css'
  local css = load_css(path)
  if not css then return nil, 'theme not found: ' .. path end
  css = strip_media(css)

  -- 1. :root custom properties (later files/blocks override earlier)
  local vars = {}
  each_block(css, function(sel, body)
    if sel == ':root' then
      -- Stop the value at ';' OR a newline: a declaration missing its trailing
      -- semicolon (blackout-gamer's '--bg-color: #000000' + CRLF) would else
      -- swallow every following custom property.
      for k, v in body:gmatch('(%-%-[%w-]+)%s*:%s*([^;\r\n]+)') do
        vars[k] = v:match('^%s*(.-)%s*$')
      end
    end
  end)
  local function var(n) return resolve(vars['--' .. n], vars) end

  -- 1b. body/html defaults. Many themes set NO explicit heading color or font:
  -- headings inherit `body { color; font-family }`. `html { font-size }` is the
  -- rem/em base. Read these so fallbacks match the theme instead of our guess.
  local rem_base = REM_BASE
  local body_color, body_font, body_bg
  each_block(css, function(sel, body)
    local s = sel:gsub('%s+', ' '):gsub('^%s*(.-)%s*$', '%1')
    if s == 'html' or s == 'body' or s == 'html, body' then
      local fs = body:match('font%-size%s*:%s*(%d+)px')
      if fs and s:find('html') then rem_base = tonumber(fs) end
      local col = body:match('[;%s]color%s*:%s*([^;]+)')
      if col and not body_color then body_color = norm_hex(resolve(col, vars)) end
      local bgv = body:match('background%s*%-?color?%s*:%s*([^;]+)')
      if bgv and not body_bg then body_bg = norm_hex(resolve(bgv, vars)) end
      local fam = body:match('font%-family%s*:%s*([^;]+)')
      if fam and not body_font then body_font = resolve(fam, vars) end
    end
  end)

  -- 2. heading rules, document order, later wins. A block styles a heading
  -- level when any comma-part resolves to exactly hN (after stripping a leading
  -- '#write' + combinator and trailing pseudo-classes). Descendant parts like
  -- 'h1 code' or 'h1 a' are skipped so inner-element rules don't leak.
  local function heading_levels(sel)
    local levels = {}
    for part in sel:gmatch('[^,]+') do
      local p = part:match('^%s*(.-)%s*$')
      p = p:gsub('^#write%s*[>+]?', '')
      local l, rest = p:match('^h([1-6])(.*)$')
      -- accept hN plus trailing pseudo-classes only; a space means a descendant
      -- target ('h1 code', 'h1 a') which styles inner elements, not the heading
      if l and not rest:find('%s') and (rest == '' or rest:match('^(:[%w%-%(%)\'"=]+)+$')) then
        levels[#levels + 1] = tonumber(l)
      end
    end
    return levels
  end

  local headings = {}
  local default_color = var('primary-color') or var('text-color') or body_color
  local default_font = map_font(body_font) or 'Cantarell'
  for lvl = 1, 6 do
    headings[lvl] = {
      px = DEFAULT_PX[lvl],
      color = default_color,
      font = default_font,
      weight = 'bold',
      align = 'left',
    }
  end
  each_block(css, function(sel, body)
    for _, lvl in ipairs(heading_levels(sel)) do
      local h = headings[lvl]
      local size = body:match('font%-size%s*:%s*([%d.]+)r?em')
      if size then
        h.px = math.floor(tonumber(size) * rem_base + 0.5)
      else
        size = body:match('font%-size%s*:%s*(%d+)px')
        if size then h.px = tonumber(size) end
      end
      -- ONLY 'color' (text) and 'background-color' (pill). border-color /
      -- outline-color etc. must NOT become the heading text color (newsprint's
      -- h1 border-color #c5c5c5 was rendering the heading nearly invisible).
      for prop, val in body:gmatch('([%w-]-color)%s*:%s*([^;]+)') do
        local hex = norm_hex(resolve(val, vars))
        if hex then
          if prop == 'background-color' then
            h.bg = hex
          elseif prop == 'color' then
            h.color = hex
          end
        end
      end
      if body:match('text%-align%s*:%s*center') then h.align = 'center' end
      local fam = body:match('font%-family%s*:%s*([^;]+)')
      if fam then h.font = map_font(resolve(fam, vars)) or h.font end
    end
  end)

  -- 3. misc colors
  local colors = {
    text = norm_hex(var('text-color')) or body_color,
    primary = norm_hex(var('primary-color')),
    bg = norm_hex(var('bg-color')) or body_bg,
    block_bg = norm_hex(var('block-bg-color')),
    quote_bg = norm_hex(var('quote-block-bg-color')) or norm_hex(var('block-bg-color')),
    marker = norm_hex(var('marker-color')),
    highlight = norm_hex(var('highlight-color')),
    header_span = norm_hex(var('header-span-color')) or norm_hex(var('primary-color')),
    code_fg = norm_hex(var('code-color')) or norm_hex(var('primary-color')),
    hr = '#808080',
  }
  -- Light themes (github, whitey, pixyll) set no --bg-color: the browser
  -- default is white. Infer the canvas from the text color's luminance so a
  -- light theme never renders dark text on the dark colorscheme background.
  -- Unknown (no text color at all) defaults to light.
  if not colors.bg then
    local text_eff = colors.text or colors.primary
    if not text_eff then
      colors.bg = '#ffffff'
    else
      colors.bg = is_dark(text_eff) and '#ffffff' or '#1e1e1e'
    end
  end
  each_block(css, function(sel, body)
    if sel == 'hr' then
      local c = body:match('solid%s+([^;]+)')
      c = norm_hex(resolve(c, vars))
      if c then colors.hr = c end
    end
  end)

  -- 4. content column width
  local max_width = 950
  each_block(css, function(sel, body)
    if sel == '#write' then
      local w = body:match('max%-width%s*:%s*(%d+)px')
      if w then max_width = tonumber(w) end
    end
  end)

  -- Heading text color must never be nil: magick '-fill nil' renders nothing.
  -- Fall back to the theme's text/primary color, else a luminance-appropriate
  -- default so light themes get dark headings and dark themes light ones.
  local fallback = colors.text or colors.primary or (is_dark(colors.bg) and '#e0e0e0' or '#333333')
  for lvl = 1, 6 do
    headings[lvl].color = headings[lvl].color or fallback
  end
  -- Themes that set text color on a selector we don't read (pixyll's #333 on a
  -- non-body rule) still need a body fg, or Normal keeps the colorscheme's
  -- light gray and washes out on the inferred white canvas.
  colors.text = colors.text or fallback

  return {
    name = name,
    colors = colors,
    headings = headings,
    max_width_px = max_width,
  }
end

return M
