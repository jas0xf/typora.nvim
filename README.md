<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/wordmark-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="assets/wordmark-light.png">
    <img src="assets/wordmark-dark.png" alt="typora.nvim" width="420">
  </picture>
</p>

<h3 align="center">
  Real Typora typography, CSS themes, and centered writing — native inside Neovim.
</h3>

<p align="center">
  <a href="https://neovim.io"><img src="https://img.shields.io/badge/Neovim-0.13--dev%2B-57A143?logo=neovim&logoColor=white" alt="Neovim 0.13-dev+"></a>
  <a href="https://sw.kovidgoyal.net/kitty/graphics-protocol/"><img src="https://img.shields.io/badge/Kitty%20Graphics-Ghostty%20%7C%20Kitty-4870AC?logo=ghostty&logoColor=white" alt="Kitty Graphics Protocol"></a>
  <a href="#theme-gallery"><img src="https://img.shields.io/badge/Themes-Typora%20CSS-1E222A" alt="Typora CSS Themes"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-34A853" alt="MIT License"></a>
</p>

<p align="center">
  <a href="#theme-gallery">Themes</a> ·
  <a href="#live-reveal">Live Reveal</a> ·
  <a href="#rich-markdown">Rich Markdown</a> ·
  <a href="#how-it-works">How It Works</a> ·
  <a href="#quick-start">Quick Start</a> ·
  <a href="#configuration">Configuration</a> ·
  <a href="#commands">Commands</a>
</p>

<p align="center">
  <img src="assets/demo-hero.gif" width="100%" alt="typora.nvim demo: real-type headings, cursor-line raw reveal, live theme switching across Lapis Dark, GitHub, Newsprint, and Blackout Gamer, plus tables, code blocks, and LaTeX math">
</p>

**typora.nvim** brings Typora's distraction-free, editorial writing experience into Neovim using your actual Typora `.css` themes. Headings render as **real type** (Cantarell, Noto Serif CJK, pill backgrounds, and CSS point sizes) via the Kitty graphics protocol (`vim.ui.img`), while [render-markdown.nvim](https://github.com/MeanderingProgrammer/render-markdown.nvim) handles inline formatting, tables, code blocks, and math inside a **symmetric centered writing column**.

- **Real-type headings & local images** — Renders `h1`–`h6` (with native CJK serif support) via ImageMagick + disk caching, and places them flicker-free in Ghostty and Kitty.
- **Typora-style cursor reveal** — Move onto any heading to instantly reveal and edit the raw `# markdown`; move away to restore the rendered type.
- **Drop-in Typora CSS themes** — Parses `:root` variables, `@import` chains, `#write` rules, and light/dark palettes directly from your Typora `themes/` folder.
- **Centered page & enhanced elements** — Dual filler windows frame a centered column, while `tables.lua` adds pipe-less GFM tables and `typora-latex` adds Unicode super/subscripts and roots.

---

<a id="theme-gallery"></a>

## Theme Gallery

Switch between any installed Typora theme on the fly with `:TyporaTheme <name>`. Light and dark palettes automatically adapt `Normal`, `CursorLine`, `Visual`, inline highlights, code blocks, and tables.

<table>
  <tr>
    <td width="50%">
      <img src="assets/theme-lapis-dark.png" width="100%" alt="Lapis Dark theme in Ghostty">
      <p align="center"><strong>Lapis Dark</strong> — <code>lapis-dark</code> (centered serif H1, slate H2 pills)</p>
    </td>
    <td width="50%">
      <img src="assets/theme-github.png" width="100%" alt="GitHub light theme in Ghostty">
      <p align="center"><strong>GitHub</strong> — <code>github</code> (clean light canvas &amp; adaptive CursorLine)</p>
    </td>
  </tr>
  <tr>
    <td width="50%">
      <img src="assets/theme-newsprint.png" width="100%" alt="Newsprint theme in Ghostty">
      <p align="center"><strong>Newsprint</strong> — <code>newsprint</code> (warm editorial paper &amp; serif headings)</p>
    </td>
    <td width="50%">
      <img src="assets/theme-blackout-gamer.png" width="100%" alt="Blackout Gamer theme in Ghostty">
      <p align="center"><strong>Blackout Gamer</strong> — <code>blackout-gamer</code> (pure <code>#000000</code> OLED neon)</p>
    </td>
  </tr>
</table>

---

<a id="live-reveal"></a>

## Typora-Style Live Reveal

Like Typora, **typora.nvim** keeps your cursor line editable in raw Markdown while keeping the rest of the document rendered as crisp type — hiding and re-placing placements in place without re-uploading PNGs.

<table>
  <tr>
    <td width="50%">
      <img src="assets/reveal-reading.png" width="100%" alt="Reading mode: H2 rendered as a slate pill">
      <p align="center"><strong>Reading</strong> — Cursor elsewhere; <code>H2</code> renders as real type</p>
    </td>
    <td width="50%">
      <img src="assets/reveal-editing.png" width="100%" alt="Editing mode: cursor on H2 reveals raw markdown">
      <p align="center"><strong>Editing</strong> — Cursor on line reveals raw <code>## ...</code> instantly</p>
    </td>
  </tr>
</table>

---

<a id="rich-markdown"></a>

## Rich Markdown: Tables, Code & LaTeX

<p align="center">
  <img src="assets/demo-rich-elements.png" width="100%" alt="Pipe-less GFM tables, bounded Python code blocks with # comments intact, and Unicode LaTeX math">
</p>

- **Pipe-less GFM tables** — `tables.lua` patches `render-markdown.nvim` so tables omitting outer pipes (`Left | Center | Right`) align onto a clean grid.
- **Fence-aware heading detection** — `# comments` inside ` ```python ` / `~~~` code blocks and YAML frontmatter stay code, never rendered as headings.
- **Unicode LaTeX math** — `bin/typora-latex` wraps `latex2text` with Unicode superscripts/subscripts (`x²`, `∫₀¹`), roots (`∛`), and binomials.

---

<a id="how-it-works"></a>

## How It Works

<p align="center">
  <img src="assets/architecture.png" width="100%" alt="typora.nvim architecture: Typora CSS -> theme.lua -> render.lua, hl.lua + tables.lua, column.lua -> Ghostty / Kitty">
</p>

| Module | Responsibility |
|---|---|
| `lua/typora/theme.lua` | Parses Typora CSS (`:root` variables, `@import` chains, `#write h1`–`h6`, `max-width`) |
| `lua/typora/render.lua` | Generates & disk-caches heading PNGs via `magick`; manages `vim.ui.img` placements & cursor reveal |
| `lua/typora/column.lua` | Creates symmetric left & right filler windows so backgrounds and `cursorline` clip to page width |
| `lua/typora/hl.lua` | Maps theme colors onto `Normal`, `CursorLine`, `Visual`, and `RenderMarkdown*` groups |
| `lua/typora/tables.lua` | Synthesizes missing edge pipes for GFM pipe-less tables |
| `bin/typora-latex` | `latex2text` wrapper adding Unicode super/subscripts, roots, and binomials |

---

<a id="quick-start"></a>

## Quick Start

### Requirements

- **Neovim `>= 0.13-dev`** (required for `vim.ui.img`; older Neovim degrades to styled text).
- **Ghostty** or **Kitty** (Kitty graphics protocol) over a local terminal or direct `ssh`.
- **ImageMagick** (`magick`) for rendering heading PNGs.
- **Fonts**: `Cantarell` and `Noto Serif CJK SC` (or the fonts referenced by your Typora theme).
- **Typora themes**: `.css` files in `~/.config/Typora/themes` (Linux) or `~/Library/Application Support/abnerworks.Typora/themes` (macOS).
- *Optional (math)*: `pylatexenc` (`latex2text`) and the `latex` treesitter parser.

> [!NOTE]
> `mosh` and `tmux` (without APC passthrough) strip Kitty graphics escape sequences. To see real-type heading images over remote sessions, connect with direct `ssh` or [Eternal Terminal (`et`)](https://eternalterminal.dev/).

### Install with `lazy.nvim`

```lua
return {
  {
    'MeanderingProgrammer/render-markdown.nvim',
    dependencies = { 'nvim-treesitter/nvim-treesitter', 'nvim-tree/nvim-web-devicons' },
    opts = {
      render_modes = { 'n', 'v', 'i', 'c' },
      heading = {
        border = false,
        sign = false,
        icons = { '', '', '', '', '', '' },
        position = 'overlay',
        width = 'block',
      },
      code = { width = 'full' },
      pipe_table = { alignment_indicator = '─' },
      latex = {
        converter = vim.fn.stdpath('data') .. '/lazy/typora.nvim/bin/typora-latex',
        position = 'replace',
      },
    },
  },
  {
    'jas0xf/typora.nvim',
    lazy = false,
    dependencies = { 'MeanderingProgrammer/render-markdown.nvim' },
    config = function()
      require('typora').setup({
        theme = 'lapis-dark',
        cell = { w = 8, h = 20 }, -- adjust to match your terminal cell size in pixels
        filetype = { 'markdown' },
        background = nil,         -- nil = theme bg, '#hex' = override, false = colorscheme
        center_all = false,       -- true = center all headings; false = follow theme
      })
    end,
  },
}
```

---

<a id="configuration"></a>

## Configuration

| Option | Default | Description |
|---|---|---|
| `theme` | `'lapis-dark'` | Initial theme name (without `.css`) from your Typora themes directory |
| `themes_dir` | auto-detected | Custom path to Typora `.css` themes (defaults to Linux/macOS Typora path) |
| `cell` | `{ w = 9, h = 20 }` | Terminal character cell size in pixels (`window_px / columns`) for 1:1 image scaling |
| `filetype` | `{ 'markdown' }` | Buffer filetypes where Typora rendering & centered margins activate |
| `background` | `nil` | `nil` uses theme `--bg-color`, `'#hex'` overrides canvas, `false` keeps colorscheme bg |
| `center_all` | `false` | `true` centers every heading; `false` follows the theme CSS (`lapis` centers `h1` only) |

---

<a id="commands"></a>

## Commands

- `:TyporaTheme <name>` — Switch theme with tab completion from your Typora themes directory.
- `:TyporaToggle` — Toggle Typora layout, margins, and heading images on/off for the session.
- `:TyporaInfo` — Print diagnostics (Neovim version, Kitty graphics status, active theme, cell size).

## Tests

```bash
bash tests/run.sh
```

## License

[MIT](LICENSE) © 2026 jas0xf
