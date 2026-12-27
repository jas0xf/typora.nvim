-- typora.nvim — Typora-style markdown: theme CSS -> colors + real-type
-- heading images (vim.ui.img) on top of render-markdown.nvim.
-- Requires nvim >= 0.13-dev for images; degrades to styled text below.
local M = {}

M.version = '0.1.0'

local state = { theme = nil, theme_name = nil, enabled = true, config = nil }

local function ft_enabled(buf)
  local ft = vim.bo[buf].filetype
  for _, f in ipairs(state.config and state.config.filetype or {}) do
    if ft == f then return true end
  end
  return false
end

local function refresh_all()
  if not state.enabled or not state.theme then return end
  local render = require('typora.render')
  local column = require('typora.column')
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local ok_buf, buf = pcall(vim.api.nvim_win_get_buf, win)
    if ok_buf then
      -- apply() resets the gutter on non-markdown windows (theme unused there)
      column.apply(win, state.theme)
      if ft_enabled(buf) then
        if vim.wo[win].conceallevel < 2 then vim.wo[win].conceallevel = 2 end
        render.refresh(win)
      end
    end
  end
end

-- Reposition images only (no column.apply): the gutter/margin don't change on
-- a scroll or cursor move, so recomputing the whole layout every step is pure
-- lag. render.refresh still does the cursor-line reveal + re-places moved
-- images from the cached gutter.
local function reposition_all()
  if not state.enabled or not state.theme then return end
  local render = require('typora.render')
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local ok, buf = pcall(vim.api.nvim_win_get_buf, win)
    if ok and ft_enabled(buf) then render.refresh(win) end
  end
end

-- screenpos() is our only source for an image's ROW, and it can lag the redraw
-- by a frame (worst near a reflowing region like a wrapped table). So: an
-- immediate coalesced pass keeps images tracking the scroll (low latency), and
-- a debounced settle pass 24ms after scrolling STOPS re-reads settled geometry
-- and self-corrects any row that was placed from a stale screenpos. The settle
-- pass is cheap — render.refresh only re-places images whose row actually moved.
local reposition_queued = false
local settle_timer = vim.uv.new_timer()
local function reposition_soon()
  if not reposition_queued then
    reposition_queued = true
    vim.schedule(function()
      reposition_queued = false
      reposition_all()
    end)
  end
  -- Settle pass: re-read settled screenpos and correct any row placed from a
  -- stale read. No global nuke — clearing moved images' old cells is done
  -- per-image in render.refresh (placement-delete before re-place), which is
  -- fast (no re-upload) and doesn't blink the whole screen on a cursor move.
  settle_timer:stop()
  settle_timer:start(24, 0, vim.schedule_wrap(reposition_all))
end

-- Full refresh (layout + images) for events that actually change geometry.
-- Deferred one frame so screenpos reflects the new layout (a resize/margin
-- change moves the gutter, which screenpos().col would otherwise read stale).
local refresh_queued = false
local function refresh_soon()
  if refresh_queued then return end
  refresh_queued = true
  vim.schedule(function()
    refresh_queued = false
    vim.defer_fn(refresh_all, 16)
  end)
end

function M._load_theme(name)
  local theme = require('typora.theme')
  local t, err = theme.load(name)
  if not t then
    vim.notify('typora: ' .. tostring(err), vim.log.levels.WARN)
    return false
  end
  state.theme, state.theme_name = t, name
  require('typora.hl').apply(t, state.config.background)
  require('typora.render').set_theme(t)
  refresh_all()
  return true
end

function M.current_theme()
  return state.theme_name
end

function M._toggle()
  state.enabled = not state.enabled
  if not state.enabled then
    local render = require('typora.render')
    local column = require('typora.column')
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      local ok_buf, buf = pcall(vim.api.nvim_win_get_buf, win)
      if ok_buf and ft_enabled(buf) then
        render.clear(buf)
        column.reset(win)
      end
    end
  else
    refresh_all()
  end
end

function M.setup(opts)
  opts = opts or {}
  state.config = {
    theme = opts.theme or 'lapis-dark',
    cell = opts.cell or { w = 9, h = 20 },
    filetype = opts.filetype or { 'markdown' },
    -- editor background: a hex string overrides the theme's --bg-color,
    -- nil uses the theme's own background, false leaves the colorscheme's
    -- (the side gutter still syncs to Normal so nothing reads as a separate color).
    background = opts.background,
    -- center every heading on the window center, not just the ones the theme
    -- marks text-align:center (lapis centers h1 only).
    center_all = opts.center_all or false,
    themes_dir = opts.themes_dir,
  }
  require('typora.theme').configure({
    themes_dir = state.config.themes_dir,
  })
  require('typora.column').configure({
    filetypes = state.config.filetype,
    cell_w = state.config.cell.w,
  })
  require('typora.render').configure({
    cell_w = state.config.cell.w,
    cell_h = state.config.cell.h,
    filetypes = state.config.filetype,
    center_all = state.config.center_all,
  })
  -- Let render-markdown render GFM tables that omit the surrounding pipes.
  pcall(require('typora.tables').patch)

  M._load_theme(state.config.theme)

  vim.api.nvim_create_user_command('TyporaTheme', function(ev)
    M._load_theme(ev.args)
  end, { nargs = 1, complete = function() return require('typora.theme').list() end })
  vim.api.nvim_create_user_command('TyporaToggle', function()
    M._toggle()
  end, {})
  local function under_mosh()
    local ok, res = pcall(function()
      local pid = vim.fn.getpid()
      for _ = 1, 8 do
        if not pid or pid <= 1 then return false end
        local f = io.open('/proc/' .. pid .. '/status', 'r')
        if not f then return false end
        local s = f:read('*a')
        f:close()
        local name = s:match('Name:%s*(%S+)')
        if name and name:find('mosh%-server') then return true end
        pid = tonumber(s:match('PPid:%s*(%d+)'))
      end
      return false
    end)
    return ok and res == true
  end

  vim.api.nvim_create_user_command('TyporaInfo', function()
    local render = require('typora.render')
    local kg = render.enabled()
    local parts = {
      'typora.nvim ' .. M.version,
      'nvim: ' .. tostring(vim.version()),
      'kitty graphics: ' .. tostring(kg),
      'theme: ' .. tostring(state.theme_name),
      ('cell: %dx%d'):format(state.config.cell.w, state.config.cell.h),
      'enabled: ' .. tostring(state.enabled),
    }
    if not kg then
      if under_mosh() then
        parts[#parts + 1] = '(inside mosh-server — mosh strips Kitty graphics; reconnect with direct ssh)'
      elseif vim.env.TMUX then
        parts[#parts + 1] = '(inside tmux — Kitty graphics blocked; run outside tmux)'
      else
        parts[#parts + 1] = '(terminal did not reply to Kitty graphics query)'
      end
    end
    vim.notify(table.concat(parts, ' | '), vim.log.levels.INFO)
  end, {})

  local group = vim.api.nvim_create_augroup('Typora', { clear = true })
  -- At BufWinEnter during startup the UI is often not attached yet, so the
  -- first refresh is a no-op and nothing is transmitted. Once a UI attaches we
  -- need one real transmit. Warm up with a few bounded refreshes, then stop.
  --
  -- Crucially these do NOT clear first: a plain refresh fresh-transmits only
  -- when nothing is placed yet, and no-ops on already-placed, unchanged
  -- headings. The old clear+refresh re-uploaded every heading on every tick
  -- (measured: 25 transmits / 25 new ids in the first 2s) — that repeated
  -- delete-then-reappear is exactly the "flashes a few times on open" the user
  -- saw. Without the clear there is a single first-appearance, no re-flash.
  -- Force a (gapless) re-transmit on each startup tick. Some terminals drop or
  -- clear the first upload while they finish initializing, so a plain refresh
  -- (which no-ops on already-placed headings) can leave the images missing
  -- entirely — re-forcing is what makes them appear. Because the superseded
  -- image is deleted ~150ms later (after the new one composites), re-transmitting
  -- an already-live image is invisible: no flash. This replaces the old
  -- clear+refresh, whose same-frame delete left a blank frame and flickered.
  local function retransmit(force)
    if not state.enabled or not state.theme then return end
    local render = require('typora.render')
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      local ok, buf = pcall(vim.api.nvim_win_get_buf, win)
      if ok and ft_enabled(buf) then
        render.refresh(win, force)
      end
    end
  end
  local function bounce_from_margin()
    local column = require('typora.column')
    local win = vim.api.nvim_get_current_win()
    if column.is_margin(win) then
      local owner = column.owner_of(win)
      if owner and vim.api.nvim_win_is_valid(owner) then
        vim.api.nvim_set_current_win(owner)
      end
    end
  end
  vim.api.nvim_create_autocmd('UIEnter', {
    group = group,
    callback = function()
      bounce_from_margin()
      -- Hold the first transmit until the terminal has settled past its
      -- startup-clear window (TYPORA_SETTLE ms, default 500), then transmit
      -- ONCE — headings appear a beat after open and never re-appear, instead
      -- of the old appear->cleared->retransmit cycle that read as a flick.
      -- The final tick is a forced same-id REPLACE as insurance against a
      -- clear landing after our transmit (invisible when the image survived).
      -- Knobs: TYPORA_SETTLE (bump if it still flicks), TYPORA_WARMUP
      -- (comma-separated ms list replacing the default tick schedule).
      local settle = tonumber(vim.env.TYPORA_SETTLE) or 400
      local render = require('typora.render')
      render.on_ui_enter()
      render.arm_settle(settle)
      local ticks = {}
      for ms in (vim.env.TYPORA_WARMUP or ''):gmatch('%d+') do
        ticks[#ticks + 1] = tonumber(ms)
      end
      if #ticks == 0 then ticks = { settle + 20, settle + 1100 } end
      local last = #ticks
      for i, ms in ipairs(ticks) do
        local f = (i == last)
        vim.defer_fn(vim.schedule_wrap(function() retransmit(f) end), ms)
      end
    end,
  })
  -- heading text is hidden via a conceal extmark; needs conceallevel >= 2
  vim.api.nvim_create_autocmd('FileType', {
    group = group,
    pattern = state.config.filetype,
    callback = function(ev)
      if not state.enabled then return end
      for _, w in ipairs(vim.fn.win_findbuf(ev.buf)) do
        if vim.api.nvim_win_is_valid(w) then
          vim.wo[w].conceallevel = 2
        end
      end
    end,
  })
  -- BufWinEnter: apply the gutter synchronously. The startup warmup re-places
  -- images once the UI settles, so a possibly-stale screenpos here is harmless.
  vim.api.nvim_create_autocmd('BufWinEnter', { group = group, callback = refresh_all })
  -- Scroll / cursor: light reposition only (no column.apply) + a settle
  -- re-check. Keeping the layout recompute off this path is what makes
  -- scrolling feel smooth.
  vim.api.nvim_create_autocmd({ 'WinScrolled', 'CursorMoved', 'CursorMovedI' }, {
    group = group, callback = reposition_soon,
  })
  -- Geometry changes (window/tabline/resize): full refresh so the gutter and
  -- right margin are recomputed, deferred one frame for settled screenpos.
  vim.api.nvim_create_autocmd({ 'VimResized', 'WinNew', 'WinResized' }, {
    group = group, callback = refresh_soon,
  })
  -- zen-mode / colorschemes toggling tabline & statusline shift the grid
  -- offset of every window; re-place images when that happens.
  vim.api.nvim_create_autocmd('OptionSet', {
    group = group,
    pattern = { 'laststatus', 'showtabline' },
    -- deferred: layout (tabline removal) settles after the option lands
    callback = refresh_soon,
  })
  vim.api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI' }, {
    group = group,
    callback = function()
      if state.enabled then
        require('typora.render').schedule(vim.api.nvim_get_current_win())
      end
    end,
  })
  vim.api.nvim_create_autocmd('BufUnload', {
    group = group,
    callback = function(ev)
      require('typora.render').clear(ev.buf)
    end,
  })
  vim.api.nvim_create_autocmd('BufWinLeave', {
    group = group,
    callback = function(ev)
      vim.schedule(function()
        for _, w in ipairs(vim.api.nvim_list_wins()) do
          if vim.api.nvim_win_is_valid(w) then
            local ok, b = pcall(vim.api.nvim_win_get_buf, w)
            if ok and b == ev.buf then return end
          end
        end
        require('typora.render').clear(ev.buf)
      end)
    end,
  })
  -- :q/:wq closes only the CURRENT window. With the left/right margin fillers
  -- open that leaves extra windows, so quitting takes multiple tries. Close
  -- the margins as their markdown window is about to quit, so a single :q/:wq
  -- exits cleanly.
  vim.api.nvim_create_autocmd('QuitPre', {
    group = group,
    callback = function()
      -- QuitPre fires before the CURRENT window closes (its ev.match is the
      -- buffer name, not a window id). Close this window's margins first, while
      -- the window is still open, so they aren't orphaned as the last window
      -- (which can't be closed) — a single :q/:wq then exits.
      require('typora.column').close_margins(vim.api.nvim_get_current_win())
    end,
  })
  -- Clean up margin bookkeeping when a window closes, and bounce the cursor out
  -- of a right-margin filler if it ever lands there (it is not an editing
  -- surface).
  vim.api.nvim_create_autocmd('WinClosed', {
    group = group,
    callback = function(ev)
      require('typora.column').on_win_closed(tonumber(ev.match))
    end,
  })
  vim.api.nvim_create_autocmd('VimEnter', {
    group = group,
    callback = function()
      bounce_from_margin()
      vim.schedule(bounce_from_margin)
    end,
  })
  vim.api.nvim_create_autocmd('WinEnter', {
    group = group,
    callback = bounce_from_margin,
  })

  -- Some terminals drop vim.ui.img placements on redraw; re-send on a timer.
  -- OFF by default: measured on kitty (and the user's Ghostty log) that a
  -- periodic re-place DELETES the image, which is what made headings
  -- "flicker then disappear". Opt in with reshow_ms = <ms> if needed.
  if opts.reshow_ms then
    local timer = vim.uv.new_timer()
    timer:start(opts.reshow_ms, opts.reshow_ms,
      vim.schedule_wrap(function()
        if state.enabled then require('typora.render').reshow() end
      end))
  end

  return M
end

return M
