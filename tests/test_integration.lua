local typora = require('typora')
local column = require('typora.column')

typora.setup({ theme = 'lapis-dark', cell = { w = 9, h = 20 }, filetype = { 'markdown' } })

-- commands exist
local cmds = vim.api.nvim_get_commands({})
T_assert(cmds['TyporaTheme'] ~= nil, ':TyporaTheme registered')
T_assert(cmds['TyporaToggle'] ~= nil, ':TyporaToggle registered')

-- theme switch
vim.cmd('TyporaTheme lapis-dark')
T_assert(typora.current_theme() == 'lapis-dark', 'current theme is lapis-dark')
local bad = pcall(vim.cmd, 'TyporaTheme does-not-exist')
T_assert(typora.current_theme() == 'lapis-dark', 'failed switch keeps old theme')

-- The left/right margin fillers are real windows, so a captured handle can go
-- stale across split churn. Always re-acquire the window showing the markdown buffer.
local function mdwin()
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    local ok, b = pcall(vim.api.nvim_win_get_buf, w)
    if ok and vim.bo[b].filetype == 'markdown' then return w end
  end
end

-- markdown buffer gets filler margins (statuscolumn stays empty); lua buffer does not
vim.o.columns = 200
vim.cmd('enew!')
vim.bo.filetype = 'markdown'
vim.api.nvim_buf_set_lines(0, 0, -1, false, { '# T', 'x' })
vim.cmd('doautocmd BufWinEnter')
local mw = mdwin()
T_assert(column.has_margin(mw), 'markdown window has filler margins')
T_assert(vim.wo[mw].statuscolumn == '', 'markdown window statuscolumn stays empty')

vim.cmd('enew!')
vim.bo.filetype = 'lua'
vim.cmd('doautocmd BufWinEnter')
T_assert(not column.has_margin(vim.api.nvim_get_current_win()), 'lua window margins cleared')

-- toggle off removes margins from markdown windows, toggle on restores
vim.cmd('enew!')
vim.bo.filetype = 'markdown'
vim.cmd('doautocmd BufWinEnter')
T_assert(column.has_margin(mdwin()), 'margins back on md')
vim.cmd('TyporaToggle')
T_assert(not column.has_margin(mdwin()), 'toggle off clears margins')
vim.cmd('TyporaToggle')
T_assert(column.has_margin(mdwin()), 'toggle on restores margins')

-- FileType autocmd must not error when ev.win is nil (Neovim 0.12 compat)
vim.wo[mdwin()].conceallevel = 0
local ok_ft, err_ft = pcall(vim.cmd, 'doautocmd FileType markdown')
T_assert(ok_ft, 'FileType markdown autocmd succeeds: ' .. tostring(err_ft))
T_assert(vim.wo[mdwin()].conceallevel >= 2, 'FileType autocmd sets conceallevel >= 2')

-- Focus must never stay in a margin filler window (WinEnter bounces back to mdwin)
local cur_w = vim.api.nvim_get_current_win()
T_assert(not column.is_margin(cur_w), 'current window is not a margin window')
local margin_w
for _, w in ipairs(vim.api.nvim_list_wins()) do
  if column.is_margin(w) then margin_w = w break end
end
T_assert(margin_w ~= nil, 'found a margin window')
vim.api.nvim_set_current_win(margin_w)
T_assert(vim.api.nvim_get_current_win() == mdwin(), 'WinEnter bounced focus back to markdown owner')

T_done()
