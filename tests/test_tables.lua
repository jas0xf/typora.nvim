-- Tests for the pipe-less GFM table patch (typora.tables).
local tables = require('typora.tables')

T_assert(tables.patch() == true, 'patch applies when render-markdown is present')
T_assert(tables.patch() == true, 'patch is idempotent')

local Parser = require('render-markdown.parser.table')
local Node = require('render-markdown.lib.node')
T_assert(Parser._typora_patched == true, 'render-markdown parser marked patched')

local self = { context = { buf = 0 } }
local function child(type_, sc, ec)
  return setmetatable({ type = type_, text = '', start_row = 0, end_row = 0, start_col = sc, end_col = ec }, Node)
end
local function row(text, children, sc, ec)
  return setmetatable({
    type = 'pipe_table_row', text = text, start_row = 0, end_row = 0, start_col = sc, end_col = ec,
    for_each_child = function(_, fn) for _, c in ipairs(children) do fn(c) end end,
  }, Node)
end

-- Pipe-less row: 3 cells, 2 internal pipes -> patch must synthesize 2 edge pipes.
local pipeless = row('a | b | c', {
  child('pipe_table_cell', 0, 1), child('|', 2, 3),
  child('pipe_table_cell', 4, 5), child('|', 6, 7),
  child('pipe_table_cell', 8, 9),
}, 0, 10)
local parts = Parser.row_parts(self, pipeless, 'pipe_table_cell')
T_assert(parts ~= nil, 'pipe-less row is parsed after patch')
T_assert(parts and #parts.pipes == 4 and #parts.cells == 3,
  'edge pipes synthesized (4 pipes, 3 cells), got ' .. tostring(parts and #parts.pipes) .. '/' .. tostring(parts and #parts.cells))
T_assert(parts and parts.pipes[1].start_col == -1,
  'leading border inset one column left of the cell (no first-char clip)')

-- Fully-piped row: unchanged (orig handles it, 4 pipes / 3 cells).
local piped = row('| a | b | c |', {
  child('|', 0, 1), child('pipe_table_cell', 2, 3), child('|', 4, 5),
  child('pipe_table_cell', 6, 7), child('|', 8, 9), child('pipe_table_cell', 10, 11), child('|', 12, 13),
}, 0, 13)
local p2 = Parser.row_parts(self, piped, 'pipe_table_cell')
T_assert(p2 and #p2.pipes == 4 and #p2.cells == 3, 'piped row still parses (4/3)')

-- A row with no cells is still rejected.
local empty = row('', { child('|', 0, 1) }, 0, 2)
T_assert(Parser.row_parts(self, empty, 'pipe_table_cell') == nil, 'cell-less row rejected')

T_done()
