-- Teach render-markdown to render GFM tables that omit the surrounding pipes.
--
-- render-markdown's table parser (parser/table.lua:row_parts) bails unless
-- `#pipes == #cells + 1`, i.e. every row has BOTH a leading and a trailing pipe
-- (`| a | b | c |`). Common GFM style drops them (`a | b | c`), which treesitter
-- still parses as a `pipe_table`, but render-markdown then leaves raw.
--
-- Two-part fix:
--  1. row_parts: when it returns nil, re-collect the cells and synthesize the
--     missing edge pipe(s) so the table parses. Synthesized pipes are marked
--     `.synthetic`.
--  2. Render:row_fits: return false for rows that have synthetic edge pipes, so
--     they go through render-markdown's wrapped_row path, which re-lays every
--     cell onto the shared column grid (the in-place `row` path leaves edge-less
--     rows at their source pipe positions, so columns don't line up).
local M = {}

function M.patch()
  local ok, Parser = pcall(require, 'render-markdown.parser.table')
  if not ok or type(Parser) ~= 'table' or type(Parser.row_parts) ~= 'function' then
    return false
  end
  if Parser._typora_patched then return true end

  local okn, Node = pcall(require, 'render-markdown.lib.node')
  if not okn then return false end

  -- (1) synthesize missing edge pipes
  local orig = Parser.row_parts
  Parser.row_parts = function(self, node, cell_type)
    local parts = orig(self, node, cell_type)
    if parts then return parts end -- already a well-formed (piped) row

    local pipes, cells = {}, {}
    node:for_each_child(function(child)
      if child.type == '|' then
        pipes[#pipes + 1] = child
      elseif child.type == cell_type then
        cells[#cells + 1] = child
      end
    end)
    if #cells == 0 then return nil end

    local function edge(col)
      return setmetatable({
        type = '|', text = '|', synthetic = true,
        start_row = node.start_row, end_row = node.end_row,
        start_col = col, end_col = col,
      }, Node)
    end
    local trimmed = (node.text or ''):gsub('^%s+', ''):gsub('%s+$', '')
    if not trimmed:match('^|') then table.insert(pipes, 1, edge(node.start_col - 1)) end
    if not trimmed:match('|$') then pipes[#pipes + 1] = edge(node.end_col) end

    if #pipes ~= #cells + 1 then return nil end
    table.sort(pipes)
    table.sort(cells)
    return { pipes = pipes, cells = cells }
  end

  -- (2) route edge-less rows through the grid re-layout (wrapped_row)
  local ok2, Table = pcall(require, 'render-markdown.render.markdown.table')
  if ok2 and type(Table) == 'table' and type(Table.row_fits) == 'function' and not Table._typora_fits then
    local orig_fits = Table.row_fits
    Table.row_fits = function(self, row)
      for _, pipe in ipairs(row.pipes or {}) do
        if pipe.synthetic then return false end
      end
      return orig_fits(self, row)
    end
    Table._typora_fits = true
  end

  Parser._typora_patched = true
  return true
end

return M
