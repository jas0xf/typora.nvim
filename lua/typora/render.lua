-- Heading images: theme CSS -> ImageMagick PNG -> vim.ui.img, tracked per
-- buffer line. Unsupported terminals (no kitty graphics) degrade to
-- render-markdown's styled text — refresh() becomes a no-op.
local M = {}

local column = require('typora.column')

local ns = vim.api.nvim_create_namespace('typora')
local theme -- set via M.set_theme
local cfg = { cell_w = 9, cell_h = 20, filetypes = { 'markdown' }, center_all = false }
local cache = {} -- key -> image table
local placements = {} -- bufnr -> { [lnum] = { id = imgid, height = n } }
local deferred_del = {} -- placement_id -> true while awaiting deferred delete
local supported -- cached vim.ui.img._supported() (nil = unprobed, true/false = cached)
local probing = false -- re-entrancy guard while _supported() is polling
local pending = false

local DEBUG = vim.env.TYPORA_DEBUG ~= nil
local t0 = vim.uv.now()
local function dbg(fmt, ...)
  if not DEBUG then return end
  local ok, line = pcall(string.format, fmt, ...)
  if ok then
    local f = io.open('/tmp/typora-debug.log', 'a')
    if f then f:write(('%4dms '):format(vim.uv.now() - t0) .. line .. '\n'); f:close() end
  end
end

function M.configure(c)
  cfg.cell_w = c.cell_w or cfg.cell_w
  cfg.cell_h = c.cell_h or cfg.cell_h
  cfg.filetypes = c.filetypes or cfg.filetypes
  if c.center_all ~= nil then cfg.center_all = c.center_all end
end

function M.set_theme(t)
  theme = t
  cache = {}
  -- A theme change re-keys every heading. Visible ones get same-id-replaced by
  -- the next refresh, but OFF-SCREEN headings from the old theme are never
  -- touched, so their images linger (Ghostty keeps rendering an image until its
  -- PLACEMENT is deleted — a=d,d=p — proven empirically; a=d,d=i does nothing).
  -- Placement-delete every current image up front, then the refresh re-places
  -- the visible set fresh. A theme switch is deliberate, so the one-frame blink
  -- is fine; it is the only way to guarantee no old-theme ghost survives.
  M.clear_all()
end

-- Terminal settle gate. Some terminals (Ghostty over cmux/SSH) CLEAR freshly
-- uploaded images during their own startup repaint, a beat AFTER the UI
-- attaches. Transmitting before that moment makes headings appear, vanish,
-- then reappear on our recovery tick — that cycle is the "flicks once on
-- load", and no retransmit strategy (new id or same id) removes it, because
-- the flash is the VANISH, not the swap. So hold the first transmit until the
-- terminal has settled; raw markdown shows briefly instead (render-markdown
-- still styles it), then headings appear exactly once and stay.
local settle_at -- uv.now() ms deadline; nil = settled (no UI armed)
function M.arm_settle(ms)
  settle_at = vim.uv.now() + (ms or 0)
end
local function settled()
  return not settle_at or vim.uv.now() >= settle_at
end

function M.on_ui_enter()
  if supported == false then supported = nil end
end

function M.enabled()
  if supported ~= nil then return supported end
  if probing then return false end
  local img = vim.ui and vim.ui.img
  if not img or not img._supported then return false end -- nvim < 0.13
  -- Only query once a UI is attached: during startup/init.lua the terminal
  -- can't answer yet, and a false answer must NOT be cached forever.
  if #vim.api.nvim_list_uis() == 0 then return false end
  probing = true
  local ok, res = pcall(img._supported, { timeout = 1000 })
  probing = false
  if ok and res == true then
    supported = true
    -- First confirmed contact with the terminal: start the settle window here
    -- too, not only on UIEnter — a refresh can run in the same loop iteration
    -- the UI attaches, before that autocmd executes.
    if not settle_at then M.arm_settle(tonumber(vim.env.TYPORA_SETTLE) or 400) end
  else
    -- Cache false so non-Kitty terminals (e.g. mosh/tmux) don't re-block
    -- every CursorMoved/WinScrolled/timer event with another 1s APC timeout.
    supported = false
  end
  return supported
end

local function shq(text)
  return (text:gsub("'", "'\\''"))
end

-- Same-id kitty retransmit ---------------------------------------------------
-- vim.ui.img.set(bytes, ...) ALWAYS mints a new kitty image id, so a "forced"
-- re-transmit uploads a second image beside the live one and deletes the old a
-- beat later. On Ghostty that swap repaints the covered cells -> the one flick
-- on load. The kitty protocol instead REPLACES the texture when you transmit
-- with an id that already exists, and re-placing the same placement id at the
-- same cell is the flicker-free update we already use for cursor moves. So a
-- forced tick becomes: re-upload the bytes under the EXISTING id (recovers a
-- startup-dropped upload exactly like the old path) + re-place (no-ops if the
-- terminal already has it). No new id, no delete, nothing to flash.
--
-- vim.ui.img only hands back the *placement* id; the kitty image id is an
-- internal. Capture it by wrapping the kitty backend's set() (img.lua requires
-- the module table fresh on every call, so patching the table works).
local kitty_ids = {} -- placement_id -> kitty img_id
local function track_kitty_ids()
  local ok, kitty = pcall(require, 'vim.ui.img._kitty')
  if not ok or type(kitty) ~= 'table' or type(kitty.set) ~= 'function' then return end
  if kitty._typora_idtrack then return end
  local oset = kitty.set
  kitty.set = function(data, opts)
    local img_id, placement_id = oset(data, opts)
    kitty_ids[placement_id] = img_id
    return img_id, placement_id
  end
  kitty._typora_idtrack = true
end

local function kitty_seq(control, payload)
  local tmp = {}
  for k, v in pairs(control) do tmp[#tmp + 1] = k .. '=' .. v end
  local parts = { '\027_G' }
  if #tmp > 0 then parts[#parts + 1] = table.concat(tmp, ',') end
  if payload and payload ~= '' then parts[#parts + 1] = ';' .. payload end
  parts[#parts + 1] = '\027\\'
  return table.concat(parts)
end

-- Delete just the PLACEMENT (kitty a=d,d=i,i=<img_id>,p=<placement_id>) while
-- keeping the image data under its id. This hides the image WITHOUT moving it
-- off-screen and WITHOUT freeing the image bytes, so re-showing is a
-- flicker-free re-place (a=p), not a re-transmit.
-- (Note: a=d,d=p in the Kitty protocol is intersect-cell(x,y) and is ignored
-- without x,y coordinates; d=i with both i= and p= is the placement-by-ID delete.)
function M.kitty_del_placement(placement_id)
  local img_id = kitty_ids[placement_id]
  if not img_id then return false end
  return pcall(vim.api.nvim_ui_send, kitty_seq({
    a = 'd', d = 'i', i = img_id, p = placement_id, q = '2',
  }))
end

-- Delete all placements AND free the stored image data (a=d,d=I,i=<img_id>),
-- then release vim.ui.img's internal registry entry.
function M.kitty_free_image(placement_id)
  local img_id = kitty_ids[placement_id]
  if img_id then
    pcall(vim.api.nvim_ui_send, kitty_seq({
      a = 'd', d = 'I', i = img_id, q = '2',
    }))
  end
  pcall(vim.ui.img.del, placement_id)
  kitty_ids[placement_id] = nil
  deferred_del[placement_id] = nil
end

function M.kitty_replace(placement_id, bytes, opts)
  local img_id = kitty_ids[placement_id]
  if not img_id then return false end
  if not pcall(vim.api.nvim_ui_send, '') then return false end
  local ok, b64 = pcall(vim.base64.encode, bytes)
  if not ok then return false end
  local pos, len = 1, #b64
  while pos <= len do
    local last = pos + 4095 >= len
    local control = { m = last and '0' or '1', q = '2' }
    if pos == 1 then
      control.f, control.a, control.t, control.i = '100', 't', 'd', img_id
    end
    if not pcall(vim.api.nvim_ui_send, kitty_seq(control, b64:sub(pos, pos + 4095))) then return false end
    pos = pos + 4096
  end
  local place = { a = 'p', i = img_id, p = placement_id, C = '1', q = '2' }
  if opts.width then place.c = opts.width end
  if opts.height then place.r = opts.height end
  if opts.zindex then place.z = opts.zindex end
  local move = string.format('\027[%d;%dH', opts.row or 1, opts.col or 1)
  return pcall(vim.api.nvim_ui_send,
    '\0277\027[?25l' .. move .. kitty_seq(place) .. '\0278\027[?25h')
end

-- Strip inline markdown so the image shows styled-plain text (Typora
-- behavior; a single magick label can't mix weights). Links keep their
-- label, emphasis markers and code ticks disappear.
function M.plain_heading(text)
  local s = text
  s = s:gsub('%[([^%]]-)%]%([^%)]*%)', '%1')
  s = s:gsub('%[([^%]]-)%]%([^%)]*%)', '%1')
  s = s:gsub('!%[([^%]]-)%]%([^%)]*%)', '%1')
  s = s:gsub('%*%*', ''):gsub('~~', '')
  s = s:gsub('[*_`]', '')
  s = s:gsub('^%s+', ''):gsub('%s+$', '')
  return s
end

-- Cell rectangle that preserves the PNG's aspect ratio as closely as whole
-- cells allow; the PNG is then resized to exactly width*CELL_W x
-- height*CELL_H so the terminal scales 1:1 (no resampling, bounded skew).
local function aspect_rect(pw, ph, cap_w)
  -- rows needed so the type is never squished below 1:1 vertically
  local height = math.max(1, math.ceil(ph / cfg.cell_h))
  local width = math.max(1, math.min(cap_w,
    math.floor(pw * (height * cfg.cell_h) / ph / cfg.cell_w + 0.5)))
  return width, height
end

-- Pure: magick command rendering heading text as transparent PNG.
function M.heading_cmd(text, h, t, out)
  return string.format(
    "magick -background none -fill '%s' -family \"%s\" -weight %s -pointsize %d label:'%s' png32:%s",
    h.color, h.font, h.weight or 'bold', h.px, shq(text), out)
end

-- Pure: wrap a text PNG in a rounded background pill (lapis h2).
function M.pill_cmd(text_png, w, h, bg, radius, out)
  local bg_png = out .. '.bg.png'
  return string.format(
    "magick -size %dx%d xc:none -fill '%s' -draw 'roundrectangle 0,0,%d,%d,%d,%d' %s"
      .. ' && magick %s %s -gravity center -composite png32:%s',
    w, h, bg, w - 1, h - 1, radius, radius, bg_png, bg_png, text_png, out)
end

local function identify(path)
  local dim = vim.fn.system('magick identify -format "%w %h" ' .. vim.fn.shellescape(path))
  local w, h = dim:match('(%d+)%s+(%d+)')
  return w and tonumber(w) or nil, h and tonumber(h) or nil
end

-- Disk cache for rendered heading PNGs, keyed by content+style+cell. Skips the
-- magick round-trips on repeat opens of the same file (the in-memory `cache`
-- only lasts a session). Files are <sha>_<w>x<h>.png under stdpath('cache').
local disk_dir
local function disk_cache_dir()
  if not disk_dir then
    disk_dir = vim.fn.stdpath('cache') .. '/typora/headings'
    vim.fn.mkdir(disk_dir, 'p')
  end
  return disk_dir
end

-- Latin-only families (Cantarell, JetBrains Mono) have no CJK glyphs, so a
-- heading with Chinese/Japanese/Korean text renders BLANK unless we swap to a
-- CJK-capable font. UTF-8 lead bytes 0xE4-0xE9/0xEA-0xEE cover CJK + Hangul.
local function has_cjk(s)
  return s:find('[\228-\239]') ~= nil
end
local function effective_font(fam)
  if not fam:find('CJK') then return 'Noto Sans CJK SC' end
  return fam
end

function M.image(text, h, t, max_w)
  local font = (has_cjk(text) and effective_font(h.font)) or h.font
  local h2 = (font == h.font) and h or setmetatable({ font = font }, { __index = h })
  local key = table.concat({ text, h2.px, h2.color, h2.bg or '', font, t.name, cfg.cell_w, cfg.cell_h }, '|')
  if cache[key] then return cache[key] end

  -- disk cache hit?
  local sha = vim.fn.sha256(key)
  for _, f in ipairs(vim.fn.glob(disk_cache_dir() .. '/' .. sha .. '_*.png', false, true)) do
    local w, hh = f:match('_(%d+)x(%d+)%.png$')
    local bytes = w and vim.fn.readblob(f) or nil
    if bytes and #bytes > 0 then
      local img = { bytes = bytes, width = tonumber(w), height = tonumber(hh), key = key }
      cache[key] = img
      return img
    end
  end

  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, 'p')
  local text_png, out = dir .. '/t.png', dir .. '/o.png'
  vim.fn.system(M.heading_cmd(text, h2, t, text_png))
  if vim.v.shell_error ~= 0 then return nil end

  if h.bg then
    local tw, th = identify(text_png)
    if tw then
      local padx, pady = math.floor(h.px * 0.4), math.floor(h.px * 0.25)
      local pw, ph = tw + 2 * padx, th + 2 * pady
      vim.fn.system(M.pill_cmd(text_png, pw, ph, h.bg, math.floor(h.px / 3), out))
      if vim.v.shell_error ~= 0 then return nil end
    else
      out = text_png
    end
  else
    out = text_png
  end

  local pw, ph = identify(out)
  if not pw then return nil end
  local max_cap = math.min(max_w or 60, vim.o.columns - 2)
  local width, height = aspect_rect(pw, ph, max_cap)
  vim.fn.system(('magick %s -resize %dx%d! %s'):format(
    vim.fn.shellescape(out), width * cfg.cell_w, height * cfg.cell_h, vim.fn.shellescape(out)))
  local img = {
    bytes = vim.fn.readblob(out),
    width = width,
    height = height,
    key = key,
  }
  cache[key] = img
  -- persist to the disk cache for future sessions
  pcall(function()
    local fh = io.open(disk_cache_dir() .. '/' .. sha .. '_' .. width .. 'x' .. height .. '.png', 'wb')
    if fh then fh:write(img.bytes); fh:close() end
  end)
  return img
end

local function heading_at(line)
  local hashes, text = line:match '^(#+)%s+(.-)%s*$'
  if not hashes or text == '' then return nil end
  local lvl = math.min(#hashes, 6)
  return lvl, text
end

-- Mark lines inside YAML frontmatter or fenced code blocks (``` / ~~~) so
-- `# comments` inside code blocks or frontmatter are never rendered as headings.
local function code_line_mask(buf, max_lnum)
  local masked = {}
  local lines = vim.api.nvim_buf_get_lines(buf, 0, max_lnum, false)
  local i = 1
  if lines[1] and lines[1]:match('^%-%-%-%s*$') then
    masked[1] = true
    i = 2
    while i <= #lines do
      masked[i] = true
      if lines[i]:match('^%-%-%-%s*$') or lines[i]:match('^%.%.%.%s*$') then
        i = i + 1
        break
      end
      i = i + 1
    end
  end
  local fence_char, fence_len
  while i <= #lines do
    local line = lines[i]
    if fence_char then
      masked[i] = true
      local close = line:match('^%s*(' .. fence_char .. '+)%s*$')
      if close and #close >= fence_len then
        fence_char, fence_len = nil, nil
      end
    else
      local f = line:match('^%s*(```+)[^`]*$') or line:match('^%s*(~~~+).*')
      if f then
        masked[i] = true
        fence_char = f:sub(1, 1)
        fence_len = #f
      end
    end
    i = i + 1
  end
  return masked
end

-- Pure: '![alt](path)' -> path (file only, no URLs), or nil.
local function inline_image_at(line, buf)
  local target = line:match('^%s*!%[.-%]%((.-)%)')
  if not target or target == '' then return nil end
  target = target:gsub('^%s+', ''):gsub('%s+$', '')
  -- strip optional title: path "title" or path 'title'
  local path = target:match('^(.-)%s+["\'].*["\']%s*$') or target
  path = path:match('^<(.*)>$') or path
  path = path:gsub('^%s+', ''):gsub('%s+$', '')
  if path == '' or path:find('://', 1, true) then return nil end
  if not path:match('^/') and not path:match('^~') then
    local bufname = vim.api.nvim_buf_get_name(buf)
    if bufname ~= '' then
      path = vim.fn.fnamemodify(bufname, ':h') .. '/' .. path
    end
  end
  path = vim.fn.fnamemodify(path, ':p')
  if vim.fn.filereadable(path) ~= 1 then return nil end
  return path
end

-- PNG file -> image table (cached by path + size).
function M.file_image(path, max_w)
  local size = vim.fn.getfsize(path)
  local key = 'file|' .. path .. '|' .. tostring(size)
  if cache[key] then return cache[key] end
  local pw, ph = identify(path)
  if not pw then return nil end
  local width, height = aspect_rect(pw, ph, max_w)
  local img = {
    bytes = vim.fn.readblob(path),
    width = width,
    height = height,
    key = key,
  }
  cache[key] = img
  return img
end

local function is_markdown(buf)
  for _, ft in ipairs(cfg.filetypes) do
    if vim.bo[buf].filetype == ft then return true end
  end
  return false
end

function M.placed(buf)
  return placements[buf] or {}
end

-- force=true re-transmits every visible heading even if our table thinks it is
-- placed. Needed because some terminals (Ghostty over SSH/cmux) drop or clear
-- the first upload during their own startup; a later forced re-transmit is what
-- actually makes the images appear. Re-transmits are gapless (see below).
-- Generate (and cache) the visible headings' PNGs without touching the
-- terminal. Called during the settle window so magick's cost overlaps the
-- wait — the transmit at the deadline is then instant.
function M.prewarm(win, buf)
  local w0, w1 = vim.fn.line('w0', win), vim.fn.line('w$', win)
  local masked = code_line_mask(buf, w1)
  for lnum = w0, w1 do
    if not masked[lnum] then
      local line = vim.api.nvim_buf_get_lines(buf, lnum - 1, lnum, false)[1] or ''
      local lvl, text = heading_at(line)
      local h = lvl and theme.headings[lvl] or nil
      if h then M.image(M.plain_heading(text), h, theme) end
    end
  end
end

function M.refresh(win, force)
  if not theme or not M.enabled() then return end
  win = (win == 0 or win == nil) and vim.api.nvim_get_current_win() or win
  if not vim.api.nvim_win_is_valid(win) then return end
  local buf = vim.api.nvim_win_get_buf(win)
  if not is_markdown(buf) then return end
  if not settled() then
    M.prewarm(win, buf)
    dbg('GATED win=%d (terminal still settling)', win)
    return
  end
  track_kitty_ids()

  local old = placements[buf] or {}
  local n_old = 0
  for _, p in pairs(old) do if p.id then n_old = n_old + 1 end end
  dbg('REFRESH win=%d already_placed=%d', win, n_old)
  local new = {}
  local cursor_line = vim.api.nvim_win_get_cursor(win)[1]
  -- Left and right margins are separate filler windows, so wsp[2] already
  -- accounts for the left filler + separator. Inside this window, only
  -- window-local textoff (if any) offsets text from wsp[2].
  local wi = vim.fn.getwininfo(win)[1]
  local textoff = (wi and wi.textoff) or 0
  local colw = math.max(1, vim.api.nvim_win_get_width(win) - textoff)
  -- vim.ui.img addresses the GLOBAL screen grid (raw ANSI row;col);
  -- screenpos() is window-relative. Offset by the window's grid position.
  local wsp = vim.fn.win_screenpos(win)
  if wsp[1] == 0 then return end -- window not displayed
  local win_top = wsp[1]
  local win_bottom = wsp[1] + vim.api.nvim_win_get_height(win) - 1
  -- A coordinate just below the grid: moving an image here hides it WITHOUT
  -- deleting it, so its id (and transmitted bytes) survive and re-showing it
  -- is a flicker-free re-place. If a terminal rejects the off-grid row we fall
  -- back to deleting (old behavior) rather than leaving it over the raw text.
  -- Off on BOTH axes: some terminals clamp an out-of-range row to the last
  -- line, so a row-only hide would drop the hidden image bottom-left over the
  -- statusline (a "residual"). Pushing the column past the right edge too means
  -- a clamped row still lands off-screen (or at worst the bottom-right corner).
  local off_row, off_col = vim.o.lines + 5, vim.o.columns + 5

  local w0, w1 = vim.fn.line('w0', win), vim.fn.line('w$', win)
  local masked = code_line_mask(buf, w1)
  for lnum = w0, w1 do
    local line = vim.api.nvim_buf_get_lines(buf, lnum - 1, lnum, false)[1] or ''
    local lvl, text
    if not masked[lnum] then lvl, text = heading_at(line) end
    local img, align
    if lvl then
      local h = theme.headings[lvl]
      img = M.image(M.plain_heading(text), h, theme, math.min(60, colw))
      -- center_all forces every heading to the shared window center;
      -- otherwise follow the theme (lapis centers h1 only).
      align = (cfg.center_all or h.align == 'center') and 'center' or 'left'
    elseif not masked[lnum] then
      local path = inline_image_at(line, buf)
      if path then
        img = M.file_image(path, math.min(60, colw))
        align = 'left'
      end
    end
    if img then
      -- stable layout: reserve space whether or not the image shows
      local blanks = {}
      for _ = 2, img.height do blanks[#blanks + 1] = { { '', 'Normal' } } end
      local mark = vim.api.nvim_buf_set_extmark(buf, ns, lnum - 1, 0, {
        id = old[lnum] and old[lnum].mark,
        virt_lines = blanks,
      })
      local entry = { mark = mark, key = img.key }
      local pos = vim.fn.screenpos(win, lnum, 1)
      local grid_row, grid_col
      if pos and pos.row > 0 then
        local text_col = textoff + 1
        local col = text_col
        if align == 'center' then
          col = text_col + math.max(0, math.floor((colw - img.width) / 2))
        end
        grid_row = wsp[1] + pos.row - 1
        grid_col = wsp[2] + col - 1
        -- Clip images that would overflow the window's bottom onto the statusline.
        if grid_row < win_top or (grid_row + img.height - 1) > win_bottom then
          grid_row = nil
        end
      end
      local prev = old[lnum]
      local same_key = prev and prev.id and prev.key == img.key
      local reuse = (not force) and same_key

      if lnum == cursor_line then
        -- Typora reveals the raw markdown on the cursor line: drop the conceal
        -- and HIDE the image off-screen (keeping its id) so leaving the line is
        -- a flicker-free re-place, not a delete + full re-transmit.
        if prev and prev.cmark then pcall(vim.api.nvim_buf_del_extmark, buf, ns, prev.cmark) end
        -- same_key (not reuse): the hide is just a re-place by id, so it is
        -- correct on forced ticks too (otherwise a warmup tick crossing the
        -- cursor line would leave the image up over the revealed raw text).
        if same_key then
          if prev.hidden then
            entry.id, entry.hidden = prev.id, true
            entry.row, entry.col = prev.row, prev.col
            entry.width, entry.height = prev.width, prev.height
          elseif prev.row and prev.col then
            -- Hide by deleting the PLACEMENT (keeps the image data): clears the
            -- cells so nothing clamps to the bottom on Ghostty, and the show
            -- path's set(id,{row}) re-places it flicker-free. Fall back to an
            -- off-screen move, then a delete, if the terminal won't take it.
            local hidden = M.kitty_del_placement(prev.id)
              or pcall(vim.ui.img.set, prev.id, {
                row = off_row, col = off_col, width = prev.width, height = prev.height,
              })
            if hidden then
              entry.id, entry.hidden = prev.id, true
              entry.row, entry.col = prev.row, prev.col -- remember the restore spot
              entry.width, entry.height = prev.width, prev.height
              dbg('HIDE lnum=%d id=%s (placement-delete) restore_row=%s', lnum, tostring(prev.id), tostring(prev.row))
            else
              pcall(vim.ui.img.del, prev.id) -- terminal won't hide off-grid
            end
          end
        end
      elseif grid_row then
        -- Show the styled image and conceal the raw text (priority above
        -- render-markdown's own conceals) so there is no double text.
        entry.cmark = vim.api.nvim_buf_set_extmark(buf, ns, lnum - 1, 0, {
          id = prev and prev.cmark,
          end_row = lnum - 1, end_col = #line,
          conceal = '', priority = 100,
        })
        if reuse then
          entry.id = prev.id
          entry.width, entry.height = img.width, img.height
          -- re-place when it was hidden (coming back) or the position moved;
          -- an unchanged, already-shown image needs no call at all.
          if prev.hidden or prev.row ~= grid_row or prev.col ~= grid_col then
            -- Moving (not a restore-from-hide): delete the OLD placement first
            -- so the terminal clears the vacated cells (Ghostty leaves a ghost
            -- on a bare re-place), then re-place at the new row. The image data
            -- stays in the terminal, so this is a fast re-place, not a
            -- re-upload — and unlike a global nuke it never blinks the whole
            -- screen on a cursor move.
            if not prev.hidden then M.kitty_del_placement(prev.id) end
            if pcall(vim.ui.img.set, prev.id, {
              row = grid_row, col = grid_col, width = img.width, height = img.height,
            }) then
              entry.row, entry.col = grid_row, grid_col
            else
              entry.id = nil
            end
          else
            entry.row, entry.col = prev.row, prev.col
          end
        elseif prev and prev.id then
          local moved = (not prev.hidden) and (
            prev.row ~= grid_row or prev.col ~= grid_col
            or prev.width ~= img.width or prev.height ~= img.height
          )
          if moved then M.kitty_del_placement(prev.id) end
          if M.kitty_replace(prev.id, img.bytes, {
            row = grid_row, col = grid_col, width = img.width, height = img.height,
          }) then
            -- An image is already here but we are NOT doing a plain move (the key
            -- changed — theme switch or heading edit — or this is a forced warmup
            -- tick). Re-upload the new bytes under the SAME kitty id (a=t swaps
            -- the texture in place) and re-place.
            entry.id = prev.id
            entry.row, entry.col = grid_row, grid_col
            entry.width, entry.height = img.width, img.height
            dbg('REPLACE lnum=%d id=%s row=%s col=%s', lnum, tostring(prev.id), grid_row, grid_col)
          else
            -- GAPLESS (re)transmit: place the new image, and delete the superseded
            -- one a beat LATER (once the new is composited). Deleting in the same
            -- frame makes some terminals (Ghostty) repaint the cell -> a flash.
            local ok, id = pcall(vim.ui.img.set, img.bytes, {
              row = grid_row, col = grid_col, width = img.width, height = img.height,
            })
            if ok then
              if prev and prev.id and prev.id ~= id then
                local old_id = prev.id
                deferred_del[old_id] = true
                vim.defer_fn(function() M.kitty_free_image(old_id) end, 150)
              end
              entry.id = id; entry.row, entry.col = grid_row, grid_col
              entry.width, entry.height = img.width, img.height
            end
            dbg('SET lnum=%d id=%s row=%s col=%s w=%s h=%s ok=%s', lnum, tostring(id), grid_row, grid_col, img.width, img.height, tostring(ok))
          end
        else
          local ok, id = pcall(vim.ui.img.set, img.bytes, {
            row = grid_row, col = grid_col, width = img.width, height = img.height,
          })
          if ok then
            entry.id = id; entry.row, entry.col = grid_row, grid_col
            entry.width, entry.height = img.width, img.height
          end
          dbg('SET lnum=%d id=%s row=%s col=%s w=%s h=%s ok=%s', lnum, tostring(id), grid_row, grid_col, img.width, img.height, tostring(ok))
        end
      end
      new[lnum] = entry
    end
  end

  for lnum, p in pairs(old) do
    local kept = new[lnum]
    if p.id and (not kept or kept.id ~= p.id) and not deferred_del[p.id] then
      dbg('CLEANUP lnum=%d id=%s', lnum, tostring(p.id))
      M.kitty_free_image(p.id)
    end
    if not kept then
      pcall(vim.api.nvim_buf_del_extmark, buf, ns, p.mark)
      if p.cmark then pcall(vim.api.nvim_buf_del_extmark, buf, ns, p.cmark) end
    end
  end
  placements[buf] = new
end

-- Re-send every current placement. Some terminals (Ghostty) drop
-- vim.ui.img images when the region repaints and nvim never re-issues
-- them (the API is fire-and-forget); a periodic reshow keeps them alive.
function M.reshow()
  if not M.enabled() then return end
  local win = vim.api.nvim_get_current_win()
  local ok_buf, buf = pcall(vim.api.nvim_win_get_buf, win)
  if not ok_buf or not is_markdown(buf) then return end
  local n = 0
  for _, p in pairs(placements[buf] or {}) do
    if p.id and p.row and p.width then n = n + 1
      pcall(vim.ui.img.set, p.id, {
        row = p.row, col = p.col, width = p.width, height = p.height,
      })
    end
  end
  dbg('RESHOW win=%d buf=%d count=%d', win, buf, n)
end

function M.clear(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  for _, p in pairs(placements[buf] or {}) do
    if p.id then M.kitty_free_image(p.id) end
    if p.mark then pcall(vim.api.nvim_buf_del_extmark, buf, ns, p.mark) end
    if p.cmark then pcall(vim.api.nvim_buf_del_extmark, buf, ns, p.cmark) end
  end
  placements[buf] = nil
end

function M.clear_all()
  for buf in pairs(placements) do
    for _, p in pairs(placements[buf] or {}) do
      if p.id then M.kitty_free_image(p.id) end
      if p.mark then pcall(vim.api.nvim_buf_del_extmark, buf, ns, p.mark) end
      if p.cmark then pcall(vim.api.nvim_buf_del_extmark, buf, ns, p.cmark) end
    end
    placements[buf] = nil
  end
  pcall(vim.api.nvim_ui_send, kitty_seq({ a = 'd', d = 'A', q = '2' }))
end

-- Coalesced refresh for typing: one pass per ~30ms burst.
function M.schedule(win)
  if pending then return end
  pending = true
  vim.defer_fn(function()
    pending = false
    M.refresh(win)
  end, 30)
end

return M
