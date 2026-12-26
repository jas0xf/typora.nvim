# typora.nvim

Makes Neovim render markdown like Typora using your installed Typora CSS
themes (`~/.config/Typora/themes/*.css`). Headings are drawn as **real type**
(the theme's font, point sizes, and pill backgrounds) via Kitty graphics
(`vim.ui.img`); everything else — concealed syntax markers, list bullets,
quote bars, code blocks, tables, and LaTeX math — is styled by
[render-markdown.nvim](https://github.com/MeanderingProgrammer/render-markdown.nvim)
from the parsed theme colors.

## Requirements

- **Neovim >= 0.13-dev** (needs `vim.ui.img`).
- **Ghostty or Kitty** (Kitty graphics protocol) over a direct terminal or
  `ssh` session. (`mosh` and `tmux` without APC passthrough strip Kitty
  graphics sequences, degrading headings to plain text.)
- **ImageMagick** (`magick`) for rendering heading PNGs.
- **Fonts**: Cantarell + Noto Serif CJK SC (or the theme's configured fonts).
- Optional for math: `pylatexenc` (`latex2text`) + `latex` treesitter parser,
  used via `bin/typora-latex`.

## Installation (`lazy.nvim`)

```lua
return {
  dir = vim.fn.expand('~/Repo/Workspace/typora.nvim'),
  name = 'typora.nvim',
  main = 'typora',
  lazy = false,
  dependencies = { 'MeanderingProgrammer/render-markdown.nvim' },
  config = function()
    require('typora').setup({
      theme = 'lapis-dark',
      cell = { w = 8, h = 20 },
      filetype = { 'markdown' },
      background = nil,   -- nil = theme background, '#hex' = override, false = colorscheme
      center_all = false, -- true = center all headings; false = follow theme
    })
  end,
}
```

## Commands

- `:TyporaTheme <name>` — switch theme with tab completion from `~/.config/Typora/themes/*.css`.
- `:TyporaToggle` — toggle Typora layout and heading images on/off for the session.
- `:TyporaInfo` — show diagnostics (version, Kitty graphics support, theme, cell metrics).

## Architecture

- `lua/typora/theme.lua` — parses Typora CSS (`:root` vars, `@import` chains, `#write h1`–`h6`, `max-width`).
- `lua/typora/render.lua` — renders heading PNGs with `magick` (disk-cached) and manages `vim.ui.img` placements, cursor-line raw reveal, and fenced code/frontmatter masking.
- `lua/typora/column.lua` — centers the markdown column with symmetric left and right filler windows, clipping backgrounds and `cursorline` to the page width.
- `lua/typora/hl.lua` — maps theme colors onto `Normal`, `CursorLine`, `Visual`, and `RenderMarkdown*` highlight groups.
- `lua/typora/tables.lua` — patches `render-markdown.nvim` to render pipe-less GFM tables.
- `bin/typora-latex` — `latex2text` wrapper adding Unicode super/subscripts, roots, and binomials.

## Tuning

If heading images look stretched or squished, measure your terminal cell size
in pixels (`window_px / columns`) and update `cell = { w = ..., h = ... }`.

## Tests

```bash
bash tests/run.sh
```
