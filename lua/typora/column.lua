-- Simulate Typora's centered max-width column using symmetric left and right
-- filler windows.
--
-- LEFT & RIGHT margins: Neovim caps `statuscolumn` to the max default gutter
-- width (2 cols when numbers are off and signcolumn='yes'), which truncates a
-- wide space gutter into `< `. Instead we frame the markdown window with two
-- narrow filler windows (leftabove + rightbelow vsplits). Both sides stay
-- symmetric, `statuscolumn` remains empty, and `hl_eol` code/blockquote
-- backgrounds plus `cursorlineopt='line'` clip cleanly to the centered column.
local M = {}

local gutters = {} -- md winid -> total left margin cells (filler + 1-col sep)
local margins = {} -- md winid -> { left = winid?, right = winid? }
local saved = {}   -- md winid -> { signcolumn = str, cursorlineopt = str }
local cfg = { filetypes = { 'markdown' }, cell_w = 9 }

function M.configure(c)
  cfg.filetypes = c.filetypes or cfg.filetypes
  cfg.cell_w = c.cell_w or cfg.cell_w
end

function M.left_cells(winwidth, max_width_px, cell_w)
  local max_cells = math.floor(max_width_px / cell_w)
  local used = math.min(winwidth, max_cells)
  return math.max(0, math.floor((winwidth - used) / 2))
end

-- Is this window one of our margin fillers? Callers iterate every window
-- and must skip these (they are windows, but not editing surfaces).
function M.is_margin(win)
  for _, m in pairs(margins) do
    if m.left == win or m.right == win then return true end
  end
  return false
end

function M.has_margin(win)
  local m = margins[win]
  if not m then return false end
  return (m.left ~= nil and vim.api.nvim_win_is_valid(m.left))
    or (m.right ~= nil and vim.api.nvim_win_is_valid(m.right))
end

-- The markdown window a margin belongs to (for focus bounce).
function M.owner_of(win)
  for md, m in pairs(margins) do
    if m.left == win or m.right == win then return md end
  end
end

local function new_margin_buf()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = false
  vim.bo[buf].filetype = ''
  return buf
end

local function setup_margin_win(mw, cells)
  pcall(vim.api.nvim_win_set_buf, mw, new_margin_buf())
  pcall(vim.api.nvim_win_set_width, mw, cells)
  vim.wo[mw].winfixwidth = true
  vim.wo[mw].statuscolumn = ''
  vim.wo[mw].number = false
  vim.wo[mw].relativenumber = false
  vim.wo[mw].signcolumn = 'no'
  vim.wo[mw].foldcolumn = '0'
  vim.wo[mw].colorcolumn = ''
  vim.wo[mw].winbar = ''
  vim.wo[mw].wrap = true
  vim.wo[mw].cursorline = false -- vsplit inherits it; keep the margin a flat panel
  vim.wo[mw].fillchars = 'eob: '
  pcall(function() vim.wo[mw].winseparator = ' ' end) -- blend the split line away
end

-- Open or resize a side-margin filler window ('left' or 'right') to `cells`.
local function set_side_margin(win, side, cells)
  if not vim.api.nvim_win_is_valid(win) then return false end
  local min_w = math.max(1, vim.o.winminwidth)
  margins[win] = margins[win] or {}
  local mw = margins[win][side]
  if cells < min_w then
    if mw and vim.api.nvim_win_is_valid(mw) then
      pcall(vim.api.nvim_win_close, mw, true)
    end
    margins[win][side] = nil
    return false
  end
  if mw and vim.api.nvim_win_is_valid(mw) then
    if vim.api.nvim_win_get_width(mw) ~= cells then
      pcall(vim.api.nvim_win_set_width, mw, cells)
    end
    return true
  end
  local cur = vim.api.nvim_get_current_win()
  vim.api.nvim_set_current_win(win)
  -- noautocmd: a plain vsplit fires BufWinEnter on the new window while it still
  -- shows the markdown buffer, re-entering apply() -> another vsplit (recursion).
  local cmd = (side == 'left') and 'noautocmd leftabove vsplit' or 'noautocmd rightbelow vsplit'
  vim.cmd(cmd)
  mw = vim.api.nvim_get_current_win()
  -- Register the margin BEFORE set_buf: set_buf fires BufWinEnter, which re-enters
  -- apply(); registered now, is_margin() is true and the re-entrant apply() skips it.
  margins[win][side] = mw
  setup_margin_win(mw, cells)
  if vim.api.nvim_win_is_valid(cur) and cur ~= mw then
    pcall(vim.api.nvim_set_current_win, cur)
  elseif vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_set_current_win, win)
  end
  return true
end

function M.close_margins(win)
  local m = margins[win]
  if not m then return end
  if m.left and vim.api.nvim_win_is_valid(m.left) then
    pcall(vim.api.nvim_win_close, m.left, true)
  end
  if m.right and vim.api.nvim_win_is_valid(m.right) then
    pcall(vim.api.nvim_win_close, m.right, true)
  end
  margins[win] = nil
end

M.close_right_margin = M.close_margins

-- WinClosed: drop bookkeeping when the markdown window or its filler goes away.
function M.on_win_closed(win)
  if margins[win] then
    local m = margins[win]
    margins[win] = nil
    gutters[win] = nil
    saved[win] = nil
    vim.schedule(function()
      if #vim.api.nvim_list_wins() <= 1 then return end
      if m.left and vim.api.nvim_win_is_valid(m.left) and #vim.api.nvim_list_wins() > 1 then
        pcall(vim.api.nvim_win_close, m.left, true)
      end
      if m.right and vim.api.nvim_win_is_valid(m.right) and #vim.api.nvim_list_wins() > 1 then
        pcall(vim.api.nvim_win_close, m.right, true)
      end
    end)
    return
  end
  for md, m in pairs(margins) do
    if m.left == win then m.left = nil end
    if m.right == win then m.right = nil end
    if m.left == nil and m.right == nil then margins[md] = nil end
  end
end

function M.apply(win, theme)
  if not vim.api.nvim_win_is_valid(win) then return 0 end
  if M.is_margin(win) then return 0 end -- never margin a margin
  local buf = vim.api.nvim_win_get_buf(win)
  local ft = vim.bo[buf].filetype
  local enabled = false
  for _, f in ipairs(cfg.filetypes) do
    if ft == f then enabled = true break end
  end
  if not enabled then
    if gutters[win] ~= nil or saved[win] ~= nil then M.reset(win) end
    return 0
  end
  -- Compute the margin from the FULL width (editor + any existing fillers +
  -- their 1-col WinSeparators) so opening fillers doesn't shrink the editor
  -- and re-trigger a smaller margin on the next pass (a feedback loop).
  local width = vim.api.nvim_win_get_width(win)
  local m = margins[win]
  if m then
    if m.left and vim.api.nvim_win_is_valid(m.left) then
      width = width + vim.api.nvim_win_get_width(m.left) + 1
    end
    if m.right and vim.api.nvim_win_is_valid(m.right) then
      width = width + vim.api.nvim_win_get_width(m.right) + 1
    end
  end
  if width <= 0 then width = vim.o.columns end

  local left = M.left_cells(width, theme.max_width_px, cfg.cell_w)
  local filler_w = left - 1 -- filler + 1-col separator = left total margin cells
  local min_w = math.max(1, vim.o.winminwidth)

  if not saved[win] then
    saved[win] = {
      signcolumn = vim.wo[win].signcolumn,
      cursorlineopt = vim.wo[win].cursorlineopt,
    }
  end
  vim.wo[win].signcolumn = 'no'
  -- Trim the cursorline to the column: 'screenline' (and 'both', which includes
  -- it) spans the whole screen row — across the margin fillers — breaking the
  -- centered-panel look. Swap the screen-spanning part for 'line' (window-only).
  local clo = vim.wo[win].cursorlineopt
  if clo:find('screenline') or clo == 'both' then
    vim.wo[win].cursorlineopt = (clo:find('number') or clo == 'both') and 'number,line' or 'line'
  end

  if filler_w >= min_w then
    set_side_margin(win, 'left', filler_w)
    set_side_margin(win, 'right', filler_w)
    local cur_m = margins[win]
    if cur_m then
      if cur_m.left and vim.api.nvim_win_is_valid(cur_m.left) and vim.api.nvim_win_get_width(cur_m.left) ~= filler_w then
        pcall(vim.api.nvim_win_set_width, cur_m.left, filler_w)
      end
      if cur_m.right and vim.api.nvim_win_is_valid(cur_m.right) and vim.api.nvim_win_get_width(cur_m.right) ~= filler_w then
        pcall(vim.api.nvim_win_set_width, cur_m.right, filler_w)
      end
    end
    gutters[win] = left
  else
    M.close_margins(win)
    gutters[win] = 0
  end
  return gutters[win]
end

function M.gutter(win)
  return gutters[win or vim.api.nvim_get_current_win()] or 0
end

function M.reset(win)
  if vim.api.nvim_win_is_valid(win) and saved[win] then
    pcall(function() vim.wo[win].signcolumn = saved[win].signcolumn end)
    pcall(function() vim.wo[win].cursorlineopt = saved[win].cursorlineopt end)
  end
  gutters[win] = nil
  saved[win] = nil
  M.close_margins(win)
end

return M
