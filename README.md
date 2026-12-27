# htmlview.nvim

[English](README.md) | [简体中文](README_zh.md)

A lightweight, **Vimium-style web browser & HTML reader** inside Neovim — featuring both an **embedded WebView2 graphical browser on Windows/WezTerm** (with persistent login, virtual cursor, visual yank, and auto-zoom) and a **Markdown preview browser** (works out of the box with `render-markdown.nvim`).

![Neovim with Lua code on the left and the HTMLView WebView2 demo with yellow letter hints on the right](doc/images/htmlview-neovim-split.png)

*In WezTerm on Windows, run `:Browser` to open the embedded WebView2 split and press `f` to show letter hints for links, buttons, and inputs.*

## Features

- **Embedded WebView2 Browser (Windows + WezTerm)**:
  - **Persistent login & cookies** stored in `%LOCALAPPDATA%\htmlview.nvim\webview-profile` (Google, YouTube, Bilibili, etc. stay signed in across sessions)
  - **Virtual cursor (`c` / arrow keys)** with smooth CDP `mouseMoved` hover events so video player controls (e.g. Bilibili / YouTube) and dropdown menus open naturally
  - **Visual selection & yank (`v`)**: extend browser text selection with `hjkl` / arrow keys and copy to the system clipboard with `<CR>` or `y`
  - **Narrow-split auto-zoom** (`0.7`–`1.0` when logical width < 1100 px) plus manual `+` / `=` / `-` / `0` zoom controls
  - **Non-conflicting window move (`<` / `>`)** and toggle (`toggle()`)
  - **Scroll target picker (`gz` / `gZ`)** for app-style pages with inner scrolling panels
  - **Persistent browsing history (`gH` / `:BrowserHistory`)** and warm reopen
  - **Automatic float hiding** so Neovim floating windows (pickers, `which-key`, help) are never covered by WebView2
- **Vimium-style Markdown preview (`:HtmlToMd` / `:WebSearch`)**:
  - 100% native Neovim buffer operations (real cursor, visual modes, text objects, search, plugins)
  - Link hints (`f` / `F`), history (`H` / `L`), omnibox (`o` / `O`), bookmarks (`b` / `m`), image viewing (`:ImgView` / `gi`)
  - Clean HTML → Markdown extraction via `trafilatura` → `beautifulsoup4` → Python stdlib `html.parser`
- **Optional Docked Chrome mode (`:Chrome`)**:
  - Align a dedicated Chrome `--app=` window with the Neovim split to reuse existing Chrome profiles and bookmarks (`gb` / `:ChromeBookmarks`)
  - Optional Native Messaging extension (`browser/extension`) for `CHROME+` page controls (`f`, `/`, `gp`, `gm`, etc.)
- **Search engine switching (`:SearchEngine`)**:
  - Supports `auto`, `bing`, `google`, `ddg`, and `wiki` (`:SearchEngine!` opens a picker)
- **Offline safe**:
  - Respects `NVIM_OFFLINE=1` or a custom `offline` callback

## Requirements

- Neovim 0.10+ (0.13 recommended for the graphical browser)
- Python 3.8+ (optional for better extraction: `pip install trafilatura beautifulsoup4`)
- **For the embedded WebView2 browser (Windows only)**:
  - Local WezTerm GUI session
  - Microsoft Edge WebView2 Runtime
  - .NET 10 SDK (only needed if rebuilding `browser/`; prebuilt binaries are included in `browser/bin/Release/net10.0-windows/`)

## Installation (`lazy.nvim`)

```lua
{
  "2774326573/htmlview.nvim",
  branch = "main",
  cmd = {
    "Browser", "BrowserHistory",
    "Chrome", "ChromeSetup", "ChromeProfile", "ChromeBookmarks",
    "SearchEngine", "HtmlToMd", "WebSearch",
    "ImgView", "HtmlCookieSet", "HtmlCookieList", "HtmlCookieClear",
  },
  keys = {
    { "<leader>mo", function() require("htmlview.browser").open() end, desc = "Open browser (home / resume)" },
    { "<leader>mt", function() require("htmlview.browser").toggle() end, desc = "Toggle browser split" },
    { "<leader>mr", function() require("htmlview.history").pick(function(url) require("htmlview.browser").open(url) end) end, desc = "Browsing history" },
    { "<leader>mH", function() require("htmlview").omnibox() end, desc = "Omnibox (URL / file / search)" },
    { "<leader>mi", function() require("htmlview").open_image() end, desc = "View image under cursor" },
    { "<leader>ms", function() require("htmlview").search() end, mode = { "n", "v" }, desc = "Web search" },
    { "<leader>me", "<cmd>SearchEngine!<cr>", desc = "Pick default search engine" },
  },
  opts = {
    offline = false,
    chrome = {
      -- Leave empty to keep all sites inside the embedded WebView2 browser.
      domains = {},
    },
    browser = {
      default = true,
      split = "right",
      home = "https://www.google.com",
    },
    search = {
      engine = "auto", -- "auto" | "bing" | "google" | "ddg" | "wiki"
      limit = 10,
    },
    keymaps = false, -- managed by lazy.nvim `keys` above
  },
}
```

## Embedded WebView2 Browser (Windows / WezTerm)

To rebuild from source:

```powershell
dotnet build browser -c Release
```

Usage:
- `:Browser` opens the home page (or resumes the warm session) in a split.
- `:Browser https://neovim.io`, `:Browser http://localhost:3000`, `:Browser ./index.html` reuse that split.
- `:BrowserHistory` opens the persistent history picker.
- `:Browser!` forces WebView2 even if the domain is listed in `chrome.domains`.

### Keymaps (Normal mode inside the browser split)

| Keys | Action |
| --- | --- |
| `o`, `O` | Open a new URL/file or edit the current URL |
| `h j k l`, `gg`, `G` | Scroll with optional count, or jump to top / bottom |
| `Ctrl-d/u`, `Ctrl-f/b` | Scroll half a page / full page |
| `gz`, `gZ` | Pick a scroll container (global / local) or reset to global scrolling |
| `c` | Toggle cursor mode (`CURSOR`) so `hjkl` moves the virtual cursor without arrow keys |
| `↑ ↓ ← →`, `<CR>` | Move virtual cursor (with counts & smooth CDP `mouseMoved` hover), click or focus input |
| `v`, `<CR>` / `y` | Toggle visual selection mode (`VISUAL`, blue cursor), extend with `hjkl`/arrows, copy to clipboard |
| `f` | Letter hints for links, buttons, and inputs (`Esc` cancels) |
| `K` | Open page context menu in a Neovim float (`hjkl`/`<CR>`/`Esc`) |
| `/`, `n`, `N`, `Esc` | Find in page / next / previous / clear highlights |
| `H`, `L`, `r`, `gh`, `gH` | Back, forward, reload, home, browsing history (`:BrowserHistory`) |
| `<`, `>` | Move browser split left / right (same as `<C-w>H` / `<C-w>L`) |
| `+` / `=`, `-`, `0` | Zoom in, zoom out, or reset to narrow-split auto-zoom |
| `gs` | Toggle search engine (`bing` ↔ `google`) |
| `gb`, `gx` | Open Chrome bookmarks / open current page in docked Chrome |
| `yy` | Yank current URL to register / clipboard |
| `gi`, `i` | Focus first visible input / hand keyboard control to the page |
| `gt` / `gT` | Translate English paragraphs locally via qtranslate and CTranslate2 / restore original. Right-click a selection to translate it. Scanning ends after 500 blocks, 60 seconds idle or 10 minutes total. |
| `gd` | List the last 100 downloads in this session. Enter opens the folder, y copies the path, q or Esc closes the list. |
| `gD` | Open system Downloads |
| `Esc×2`, `Ctrl-[` | Return from page input to Neovim (or exit `VISUAL` / `CURSOR` mode first); `Ctrl-L` edits URL |
| `gp`, `gm`, `[v`, `]v` | Play/pause media, toggle mute, seek −5 s / +5 s per count |
| `?`, `q` | Show help popup / close browser split |

> **Tip**: Because `yy` is mapped to yank the current URL, pressing `y` in `VISUAL` mode waits for `timeoutlen`; use **`<CR>`** to copy instantaneously.

### Notes

- Login state and cookies persist in `%LOCALAPPDATA%\htmlview.nvim\webview-profile`. Downloads prompt for a save location. Permission requests are denied.
- Narrow splits (logical width `< 1100 px`) automatically scale `ZoomFactor` into `[0.7, 1.0]` to prevent horizontal scrollbars. Override manually with `+` / `=` / `-`, or press `0` to restore auto-zoom.
- Only one embedded view per editor is supported. WezTerm padding defaults to `left = 10, top = 8` pixels; adjust via `opts.browser = { left = 10, top = 8 }`.
- Floating windows overlapping the browser temporarily hide WebView2 so Neovim UI stays visible.

## Markdown Preview Mode

For pure, 100% native Neovim editing and text selection:

- `:HtmlToMd [path|url]` converts the current buffer, local HTML file, or URL into a read-only Markdown buffer (`:HtmlToMd!` keeps full `<body>`).
- `:WebSearch [query]` renders search results as a navigable Markdown page.
- Inside preview buffers: `f`/`F` link hints, `H`/`L` history, `o`/`O` omnibox, `b`/`m` bookmarks, `d`/`u` scroll, `yy` yank URL, `<Tab>`/`<S-Tab>` jump links, `<CR>` open, `gi` view image, `gx` external browser, `R` toggle raw mode, `q`/`x` close.

## Docked Chrome on Windows (Optional)

Use `:Chrome https://example.org` to align a dedicated Chrome `--app=` window with the Neovim split using your existing Chrome profile.

| Command | Behavior |
| --- | --- |
| `:ChromeProfile` | Choose a Chrome profile for this Neovim session |
| `:ChromeBookmarks` / `gb` | Pick HTTP(S) bookmarks across local Chrome profiles (`!` opens in docked Chrome) |
| `:Chrome! https://example.org` | Open in a regular external Chrome tab |
| `:Browser! https://example.org` | Force embedded WebView2 even for domains in `chrome.domains` |
| `gx` in WebView2 | Open the current page in docked Chrome |

To enable `CHROME+` page controls via the Chrome extension:

1. From the plugin directory, run:
   ```powershell
   dotnet build browser -c Release
   powershell -ExecutionPolicy Bypass -File .\browser\install-host.ps1
   ```
2. Run `:ChromeSetup!` in Neovim to copy the `browser\extension` path.
3. In Chrome (`chrome://extensions`), enable **Developer mode**, click **Load unpacked**, and select `browser\extension`.
4. Reopen `:Chrome https://example.org`. The winbar displays `CHROME+` when connected.

To uninstall the native host:

```powershell
powershell -ExecutionPolicy Bypass -File .\browser\install-host.ps1 -Uninstall
```

## Commands Reference

- `:Browser [url|file]` / `:Browser!` — Open embedded WebView2 browser
- `:BrowserHistory` — Pick from persistent browsing history
- `:Chrome [url]` / `:Chrome!` — Open docked or external Chrome
- `:ChromeSetup[!]` — Show (or copy) extension folder path
- `:ChromeProfile` — Select Chrome profile
- `:ChromeBookmarks[!]` — Browse Chrome bookmarks
- `:SearchEngine[!] [auto|bing|google|ddg|wiki]` — Toggle, set, or pick default search engine
- `:HtmlToMd[!] [path|url]` — Convert HTML to Markdown preview
- `:WebSearch [query]` — Search the web
- `:ImgView [path|url]` — Open image with system viewer
- `:HtmlCookieSet` / `:HtmlCookieList` / `:HtmlCookieClear` — Manage local cookies for Markdown fetches

## Health Check & Tests

```vim
:checkhealth htmlview
```

```bash
python -m unittest discover -s tests -v
nvim --headless -u NONE --cmd "set rtp^=." -l tests/chrome_smoke.lua
nvim --headless -u NONE --cmd "set rtp^=." -l tests/htmlview_smoke.lua
```

## License

MIT
