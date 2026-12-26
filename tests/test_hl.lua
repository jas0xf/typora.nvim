local theme = require('typora.theme')
local hl = require('typora.hl')

local t = theme.load('lapis-dark')
hl.apply(t)

local function fg(name) return vim.api.nvim_get_hl(0, { name = name }).fg end
local function bg(name) return vim.api.nvim_get_hl(0, { name = name }).bg end

T_assert(fg('RenderMarkdownLink') == 0x8393ad, 'link fg = primary, got ' .. tostring(fg('RenderMarkdownLink')))
T_assert(fg('RenderMarkdownH1') == 0x8393ad, 'h1 fg = primary')
T_assert(fg('RenderMarkdownH3') == 0x8393ad, 'h3 fg = primary')
T_assert(bg('RenderMarkdownCode') == 0x080e1d, 'code bg = block_bg')
T_assert(fg('RenderMarkdownCodeInline') == 0xabbad4, 'inline code fg = code-color')
T_assert(fg('RenderMarkdownQuote') == 0x8393ad, 'quote fg = primary')
T_assert(fg('RenderMarkdownBullet') == 0x7d8a9f, 'bullet fg = marker')
T_assert(bg('RenderMarkdownH1Bg') == nil, 'h1 bg cleared (images own headings)')

-- ColorScheme reset resilience (render-markdown re-links its defaults there)
vim.cmd('doautocmd ColorScheme')
T_assert(fg('RenderMarkdownLink') == 0x8393ad, 'link fg survives ColorScheme autocmd')
T_assert(hl.last() == t, 'hl.last returns applied theme')

-- Inline highlight has dark fg on light yellow bg (lapis-dark)
T_assert(bg('RenderMarkdownInlineHighlight') == 0xffffb5, 'highlight bg = #ffffb5')
T_assert(fg('RenderMarkdownInlineHighlight') == 0x1f2328, 'highlight fg is dark on yellow bg, got ' .. tostring(fg('RenderMarkdownInlineHighlight')))

-- Light theme (github): CursorLine and RenderMarkdownCode get light bgs
local gh = theme.load('github')
hl.apply(gh)
local cl_bg = bg('CursorLine')
T_assert(cl_bg ~= nil and cl_bg > 0xe0e0e0, 'github CursorLine is light, got ' .. tostring(cl_bg))
local code_bg = bg('RenderMarkdownCode')
T_assert(code_bg ~= nil and code_bg > 0xe0e0e0, 'github RenderMarkdownCode has light bg, got ' .. tostring(code_bg))

T_done()
