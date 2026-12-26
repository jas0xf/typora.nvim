local render = require('typora.render')
local theme = require('typora.theme')

local t = theme.load('lapis-dark')

-- headless: no kitty graphics -> enabled() false, refresh must be a safe no-op
T_assert(render.enabled() == false, 'headless reports unsupported')

-- shell escaping: single quote must become '\'' ; no raw ' left unescaped
local cmd = render.heading_cmd("it's $100 \"x\" `y`", t.headings[1], t, '/tmp/out.png')
T_assert(cmd:find("'it'\\''s %$100 \"x\" `y`'", 1, false) ~= nil,
  'heading text single-quote-escaped, got: ' .. cmd)

-- CJK passes through unmodified
local cjk = render.heading_cmd('标题测试', t.headings[1], t, '/tmp/out.png')
T_assert(cjk:find('标题测试', 1, false) ~= nil, 'CJK text intact')

-- font + size from theme
T_assert(cmd:find('-family "Noto Serif CJK SC"', 1, false) ~= nil, 'font family quoted')
T_assert(cmd:find('-pointsize 32', 1, false) ~= nil, 'h1 pointsize 32')

-- inline markup stripped for the image (Typora shows styled-plain text)
T_assert(render.plain_heading('The **big** _day_ `x` [l](u) ~~d~~') == 'The big day x l d',
  'markers stripped, got [' .. render.plain_heading('The **big** _day_ `x` [l](u) ~~d~~') .. ']')
T_assert(render.plain_heading('A *b* c') == 'A b c', 'single emphasis stripped')

-- pill command for h2 (has bg)
local pill = render.pill_cmd('/tmp/text.png', 100, 40, '#47556d', 13, '/tmp/out.png')
T_assert(pill:find('roundrectangle') ~= nil and pill:find('#47556d') ~= nil, 'pill draws rounded bg')

-- image(): real magick run, cached, capped width
vim.o.columns = 40
local img = render.image('Hello World', t.headings[1], t)
T_assert(img and img.bytes and #img.bytes > 0, 'image returns bytes')
T_assert(img.width <= 38 and img.width >= 1, 'width capped to window, got ' .. img.width)
T_assert(img.height >= 2, 'h1 32px spans >=2 cells, got ' .. img.height)
local img2 = render.image('Hello World', t.headings[1], t)
T_assert(img2 == img, 'cache hit returns same table')

-- long heading cap
local long = render.image(string.rep('x', 200), t.headings[1], t)
T_assert(long.width <= 38, '200-char heading capped, got ' .. long.width)

-- refresh on a buffer with headings, unsupported terminal: no error, nothing placed
vim.cmd('enew!')
vim.bo.filetype = 'markdown'
vim.api.nvim_buf_set_lines(0, 0, -1, false, { '# Title', 'body', '## Sub' })
render.refresh(0)
T_assert(next(render.placed(vim.api.nvim_get_current_buf())) == nil, 'no images placed when unsupported')

-- forced-placement pass: stub the img API to exercise tracking logic
local calls = { set = 0, move = 0, del = 0 }
local real_set, real_del = vim.ui.img.set, vim.ui.img.del
local next_id = 100
vim.ui.img.set = function(a, b)
  if type(a) == 'string' then calls.set = calls.set + 1; next_id = next_id + 1; return next_id end
  calls.move = calls.move + 1
  return a
end
vim.ui.img.del = function(id) if id ~= math.huge then calls.del = calls.del + 1 end end
-- flip the cached support flag by re-requiring with a patched _supported
vim.ui.img._supported = function() return true end
-- fake an attached UI so enabled() will query
vim.api.nvim_list_uis = function() return { {} } end
-- headless has no rendered screen: fake line -> screen row
vim.fn.screenpos = function(_, lnum, col)
  return { row = lnum, col = col, end_row = lnum, end_col = col }
end
package.loaded['typora.render'] = nil
render = require('typora.render')
render.set_theme(t)
render.arm_settle(0) -- the test simulates an already-settled terminal
vim.api.nvim_win_set_cursor(0, { 2, 0 }) -- off both headings
render.refresh(0)
local buf = vim.api.nvim_get_current_buf()
local placed = render.placed(buf)
T_assert(placed[1] and placed[1].id, 'h1 placed at line 1')
T_assert(placed[3] and placed[3].id, 'h2 placed at line 3')
T_assert(calls.set == 2, 'two fresh placements, got ' .. calls.set)
-- second refresh: same content AND same position -> no re-send at all (no flicker)
calls.set, calls.move = 0, 0
render.refresh(0)
T_assert(calls.set == 0 and calls.move == 0, 'unchanged pass sends nothing, got set=' .. calls.set .. ' move=' .. calls.move)
-- a real scroll (screenpos shifts) -> move with dimensions, never re-transfer
local real_sp = vim.fn.screenpos
vim.fn.screenpos = function(_, lnum, col) return { row = lnum + 5, col = col } end
calls.set, calls.move = 0, 0
render.refresh(0)
T_assert(calls.set == 0 and calls.move == 2, 'scrolled pass moves with dims, got move=' .. calls.move)
vim.fn.screenpos = real_sp
render.refresh(0) -- settle images back to their true rows before the next case
-- cursor onto h1: its image is HIDDEN off-screen (id kept), spacing kept,
-- conceal dropped (raw text shows). No delete -> returning is a re-place, not
-- a re-transmit, which is what removes the jjkk flicker.
vim.api.nvim_win_set_cursor(0, { 1, 0 })
calls.del, calls.move = 0, 0
render.refresh(0)
T_assert(calls.del == 0, 'cursor-line heading is hidden, not deleted, got del=' .. calls.del)
T_assert(calls.move == 1, 'hiding moves the image off-screen once, got move=' .. calls.move)
placed = render.placed(buf)
T_assert(placed[1] and placed[1].id, 'image id kept while hidden')
T_assert(placed[1] and placed[1].hidden, 'placement marked hidden')
T_assert(placed[1] == nil or placed[1].cmark == nil, 'no conceal on cursor line (raw text visible)')
-- cursor off headings: image re-placed (moved back, never re-transferred) + concealed
vim.api.nvim_win_set_cursor(0, { 2, 0 })
calls.set, calls.move = 0, 0
render.refresh(0)
T_assert(calls.set == 0, 'returning to a heading re-places, never re-transmits, got set=' .. calls.set)
placed = render.placed(buf)
T_assert(placed[1] and placed[1].id, 'h1 image back when cursor leaves')
T_assert(placed[1] and placed[1].cmark, 'h1 raw text concealed when image shows')
-- clear removes everything (images + marks)
render.clear(buf)
T_assert(next(render.placed(buf)) == nil, 'clear empties placements')

-- aspect-preserving cell rect: 40x200 png (ratio 0.2) -> rect ratio ~0.2
local tall = '/tmp/typora_test_tall.png'
vim.fn.system('magick -size 40x200 xc:red ' .. tall)
local ti = render.file_image(tall, 60)
T_assert(ti ~= nil, 'tall png parses')
local ratio = (ti.width * 9) / (ti.height * 20)
T_assert(math.abs(ratio - 0.2) < 0.04, 'rect preserves aspect (ratio ' .. ratio .. ')')

-- inline file images: placed; URLs skipped
local png = '/tmp/typora_test_img.png'
vim.fn.system("magick -size 90x40 xc:'#4870ac' " .. png)
vim.api.nvim_buf_set_lines(0, 0, -1, false, { '![x](' .. png .. ')', '![r](https://e.com/a.png)' })
vim.api.nvim_win_set_cursor(0, { 2, 0 })
calls.set = 0
render.refresh(0)
placed = render.placed(buf)
T_assert(placed[1] and placed[1].id, 'inline file image placed')
T_assert(placed[2] == nil, 'URL image skipped')
T_assert(calls.set == 1, 'exactly one placement, got ' .. calls.set)
render.clear(buf)
vim.ui.img.set, vim.ui.img.del = real_set, real_del

-- 1. kitty_del_placement sends a=d,d=i,i=<img_id>,p=<placement_id> (never d=p)
local sent = {}
local real_ui_send = vim.api.nvim_ui_send
vim.api.nvim_ui_send = function(s) sent[#sent + 1] = s end
local kitty = require('vim.ui.img._kitty')
local real_kitty_set = kitty.set
kitty.set = function() return 4242, 9001 end
kitty._typora_idtrack = nil
package.loaded['typora.render'] = nil
render = require('typora.render')
render.set_theme(t)
render.arm_settle(0)
vim.api.nvim_buf_set_lines(0, 0, -1, false, { '# KTest', 'body' })
vim.api.nvim_win_set_cursor(0, { 2, 0 })
render.refresh(0)
sent = {}
local ok_del = render.kitty_del_placement(9001)
T_assert(ok_del == true, 'kitty_del_placement succeeds when kitty id tracked')
local seq_joined = table.concat(sent, '')
T_assert(seq_joined:find('d=i') ~= nil, 'kitty_del_placement uses d=i, got: ' .. seq_joined)
T_assert(seq_joined:find('i=4242') ~= nil, 'kitty_del_placement includes img_id i=4242')
T_assert(seq_joined:find('p=9001') ~= nil, 'kitty_del_placement includes placement_id p=9001')
T_assert(seq_joined:find('d=p') == nil, 'kitty_del_placement must not use d=p')
render.clear(buf)
kitty.set = real_kitty_set
vim.api.nvim_ui_send = real_ui_send

-- 2. No orphaned IDs when screenpos returns row=0 or cursor lands on changed heading
vim.ui.img.set = function(a, b)
  if type(a) == 'string' then calls.set = calls.set + 1; next_id = next_id + 1; return next_id end
  calls.move = calls.move + 1
  return a
end
vim.ui.img.del = function(id) if id ~= math.huge then calls.del = calls.del + 1 end end
package.loaded['typora.render'] = nil
render = require('typora.render')
render.set_theme(t)
render.arm_settle(0)
vim.api.nvim_buf_set_lines(0, 0, -1, false, { '# Orphan1', 'body' })
vim.api.nvim_win_set_cursor(0, { 2, 0 })
render.refresh(0)
T_assert(render.placed(buf)[1] and render.placed(buf)[1].id ~= nil, 'placed before screenpos=0')
local saved_sp = vim.fn.screenpos
vim.fn.screenpos = function() return { row = 0, col = 0 } end
calls.del = 0
render.refresh(0)
T_assert(calls.del == 1, 'screenpos row=0 frees previous image (no leak), got del=' .. calls.del)
T_assert(render.placed(buf)[1] and render.placed(buf)[1].id == nil, 'no id retained when grid_row=nil')
vim.fn.screenpos = saved_sp

-- cursor lands on heading whose text changed -> old image deleted (no leak)
render.refresh(0)
T_assert(render.placed(buf)[1] and render.placed(buf)[1].id ~= nil, 're-placed')
vim.api.nvim_buf_set_lines(0, 0, 1, false, { '# Orphan2' })
vim.api.nvim_win_set_cursor(0, { 1, 0 })
calls.del = 0
render.refresh(0)
T_assert(calls.del == 1, 'cursor on changed heading frees old image, got del=' .. calls.del)
render.clear(buf)
vim.win_set_cursor = nil
-- 3. Fenced code block & YAML frontmatter lines with # are NOT rendered as headings
vim.api.nvim_buf_set_lines(0, 0, -1, false, {
  '---',
  '# yaml comment',
  '---',
  '# RealHeading',
  '```python',
  '# python comment',
  '## not a heading',
  '```',
  '~~~bash',
  '# tilde comment',
  '~~~',
})
vim.api.nvim_win_set_cursor(0, { 1, 0 })
render.refresh(0)
placed = render.placed(buf)
T_assert(placed[2] == nil, 'frontmatter # comment is not a heading')
T_assert(placed[4] and placed[4].id ~= nil, 'real heading outside fence is placed')
T_assert(placed[6] == nil, 'python # comment is not a heading')
T_assert(placed[7] == nil, 'python ## comment is not a heading')
T_assert(placed[10] == nil, 'tilde # comment is not a heading')
render.clear(buf)

-- 4. Inline image with optional title is parsed and placed
vim.api.nvim_buf_set_lines(0, 0, -1, false, {
  '![titled](' .. png .. ' "hover text")',
  'body',
})
vim.api.nvim_win_set_cursor(0, { 2, 0 })
render.refresh(0)
placed = render.placed(buf)
T_assert(placed[1] and placed[1].id ~= nil, 'titled inline image placed')
render.clear(buf)

-- 5. Heading overflowing bottom of window is clipped (not placed on statusline)
local wh = vim.api.nvim_win_get_height(0)
local sp2 = vim.fn.screenpos
vim.fn.screenpos = function(_, lnum, col) return { row = wh, col = col } end
vim.api.nvim_buf_set_lines(0, 0, -1, false, { '# OverflowBottom', 'body' })
vim.api.nvim_win_set_cursor(0, { 2, 0 })
render.refresh(0)
placed = render.placed(buf)
T_assert(placed[1] == nil or placed[1].id == nil, 'multi-row heading at bottom row is clipped')
vim.fn.screenpos = sp2
render.clear(buf)

-- 6. enabled() caches false when terminal rejects Kitty graphics (no repeated blocking)
local probe_count = 0
local real_supported = vim.ui.img._supported
local real_uis = vim.api.nvim_list_uis
vim.api.nvim_list_uis = function() return { {} } end
vim.ui.img._supported = function() probe_count = probe_count + 1; return false end
package.loaded['typora.render'] = nil
local render2 = require('typora.render')
T_assert(render2.enabled() == false, 'enabled() false when terminal unsupported')
T_assert(render2.enabled() == false, 'enabled() still false on second call')
T_assert(probe_count == 1, 'enabled() caches false after one probe, got ' .. probe_count)
vim.ui.img._supported = real_supported
vim.api.nvim_list_uis = real_uis

vim.ui.img.set, vim.ui.img.del = real_set, real_del

T_done()
