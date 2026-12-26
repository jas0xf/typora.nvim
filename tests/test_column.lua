local column = require('typora.column')
local theme = require('typora.theme')

-- pure math
T_assert(column.left_cells(120, 950, 9) == 7, '120w/950px/9c -> 7, got ' .. column.left_cells(120, 950, 9))
T_assert(column.left_cells(80, 950, 9) == 0, 'narrow window -> 0')
T_assert(column.left_cells(200, 950, 9) == 47, '200w -> 47, got ' .. column.left_cells(200, 950, 9))

column.configure({ filetypes = { 'markdown' }, cell_w = 9 })

-- apply on a markdown window uses dual filler windows, leaving statuscolumn empty
local t = theme.load('lapis-dark')
vim.cmd('enew!')
vim.bo.filetype = 'markdown'
vim.o.columns = 120
local win = vim.api.nvim_get_current_win()
local left = column.apply(win, t)
T_assert(left == 7, 'apply returns 7 for 120-col window, got ' .. left)
local sc = vim.wo[win].statuscolumn
T_assert(sc == '', 'statuscolumn left empty (no < truncation), got [' .. sc .. ']')
T_assert(column.has_margin(win) == true, 'left and right filler margins opened')
T_assert(column.gutter(win) == 7, 'gutter cached')

-- non-markdown window untouched and margins cleared
vim.cmd('enew!')
vim.bo.filetype = 'lua'
local win2 = vim.api.nvim_get_current_win()
column.apply(win2, t)
T_assert(vim.wo[win2].statuscolumn == '', 'lua window untouched')
T_assert(column.has_margin(win2) == false, 'lua window has no margins')
T_assert(column.gutter(win2) == 0, 'lua window gutter 0')

T_done()
