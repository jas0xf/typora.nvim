-- Minimal init for typora.nvim headless tests.
local root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
vim.opt.runtimepath:prepend(root)
-- render-markdown is a dependency; needed to test the pipe-less table patch.
vim.opt.runtimepath:append(vim.fn.expand('~/.local/share/nvim/lazy/render-markdown.nvim'))
vim.o.termguicolors = true
vim.o.background = 'dark'

-- ASSERT_FAIL marker so run.sh can detect failures even if nvim exits 0.
local _ok = 0
function T_assert(cond, msg) -- luacheck: globals T_assert
  if not cond then
    io.stdout:write('ASSERT_FAIL: ' .. tostring(msg) .. '\n')
    vim.cmd('cquit 1')
  else
    _ok = _ok + 1
  end
end
function T_done() -- luacheck: globals T_done
  io.stdout:write(('OK: %d assertions\n'):format(_ok))
end
