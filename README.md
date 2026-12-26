# htmlview.nvim

A lightweight, **Vimium-style Markdown web browser & HTML reader** inside Neovim.

Works out of the box with `render-markdown.nvim`.

![Neovim with Lua code on the left and the HTMLView WebView2 demo with yellow letter hints on the right](doc/images/htmlview-neovim-split.png)

*In WezTerm on Windows, run `:Browser` to open the demo and press `f` to show hints for links, buttons and inputs.*

## Features

- **Vimium-style browsing**:
  - `f` / `F`: Link Hints with inline letter labels (current page / new split)
  - `H` / `L`: History back / forward (with `<BS>` / `]h` aliases)
  - `o` / `O`: Omnibox — accepts URLs, bare domains (`neovim.io`), local HTML paths, or search queries
  - `d` / `u`: Half-page scroll down / up
  - `yy`: Yank current page URL to clipboard
  - `b` / `m`: Persistent bookmarks page & toggle bookmark (`stdpath("data")/htmlview/bookmarks.json`)
  - `<Tab>` / `<S-Tab>`: Jump between links, `<CR>` open link/image
  - Top address bar (`winbar`) showing `[← →]`, bookmark star `★`, URL, history position, and `[raw]` state
- **Search results as a browser page (`:WebSearch`)**: Google -> Bing automatic fallback; results render as a navigable Markdown page in your history stack so you can `f` into a result and `H` back to pick another.
- **Clean HTML -> Markdown extraction**: Uses [`trafilatura`](https://github.com/adbar/trafilatura) when installed, falling back to `beautifulsoup4` and Python's standard library `html.parser`. HTTP client prefers `curl` -> `urllib3` -> `urllib.request`.
- **Image viewing (`:ImgView` / `gi`)**: Open local or remote images in your system image viewer.
- **Offline safe**: Respects `NVIM_OFFLINE=1` or custom `offline` callback.

## Requirements

- Neovim 0.10+
- Python 3.8+
- Optional (recommended):
  ```bash
  pip install trafilatura beautifulsoup4
  ```

## Installation (lazy.nvim)

```lua
{
  "2774326573/htmlview.nvim",
  cmd = { "Browser", "Chrome", "ChromeSetup", "ChromeProfile", "ChromeBookmarks", "HtmlToMd", "WebSearch", "ImgView" },
  keys = {
    { "<leader>mh", function() require("htmlview").open() end, desc = "HTML -> Markdown (buffer)" },
    { "<leader>mH", function() require("htmlview").omnibox() end, desc = "Browse URL / File / Search" },
    { "<leader>mi", function() require("htmlview").open_image() end, desc = "View image under cursor" },
    { "<leader>ms", function() require("htmlview").search() end, mode = { "n", "v" }, desc = "Web Search (Google -> Bing)" },
  },
  opts = {
    keymaps = false, -- managed by lazy.nvim `keys` above
  },
}
```

## Graphical browser prototype for Windows

Run `dotnet build browser -c Release` from the plugin directory with the .NET 10 SDK.
Use a local Windows WezTerm session with WebView2 Runtime and Neovim 0.13.
The original Markdown commands do not require this build.

- `:Browser` opens a self-contained demo in a right split.
- `:Browser https://neovim.io`, `:Browser http://localhost:3000` and
  `:Browser ./index.html` reuse that split.
The browser split starts in Neovim Normal mode. The window bar shows the current
address, focus and find results. Mappings apply only in this buffer.

| Keys | Action |
| --- | --- |
| `o`, `O` | Enter a URL or local path, or edit the current address with Neovim input |
| `h j k l`, `gg`, `G` | Scroll with an optional count, or go to the top or bottom |
| `Ctrl-d/u`, `Ctrl-f/b` | Scroll half a page or a full page |
| `gz`, `gZ` | Pick a scroll container (global/local) or reset to global scrolling |
| `c` | Toggle cursor mode (`CURSOR`) so `hjkl` moves the virtual cursor without arrow keys |
| `↑ ↓ ← →`, `<CR>` | Move the virtual cursor (supports counts, dispatches smooth hover `mouseMoved`), click or focus input |
| `v`, `y` / `<CR>` | Enter visual selection mode (`VISUAL`, blue cursor) to extend page selection and copy to clipboard |
| `f` | Type the letters shown on a link, button or input. Esc cancels |
| `K` | Open the page context menu at the pointer, falling back to the viewport center |
| `/`, `n`, `N` | Find in the page, next match, previous match. Esc clears the highlights |
| `H`, `L`, `r`, `gh`, `gH` | Back, forward, reload, home, browsing history (`:BrowserHistory`) |
| `<`, `>` | Move the browser split left or right (same as `<C-w>H` / `<C-w>L`) |
| `+` / `=`, `-`, `0` | Zoom in, zoom out, or reset to narrow-split auto-zoom |
| `yy` | Copy the current URL to a register |
| `gi`, `i` | Focus the first visible input or hand keyboard control to the page |
| `Esc`, `Ctrl-[` | Return from the page to Neovim (or exit `VISUAL`/`CURSOR` mode first). Ctrl-L edits the URL from the page |
| `gp`, `gm` | Play or pause media, toggle the media element's mute state |
| `[v`, `]v` | Seek backward or forward by five seconds per count |
| `q` | Close the browser split |

Hints and media controls target the top-level document. For embedded players
or custom web controls, use `i` or click the page. If a site replaces the
context menu, `K` invokes the site's own right-click behavior.

On Windows with WezTerm, local 1280×720 test clips at 30 fps played all
150 frames with no drops in MP4 (H.264/AAC) and WebM (VP9, silent). The
MP4 produced a nonzero Windows audio session peak. Streaming services,
DRM and hardware output were not tested.

A WebView2 child window covers the scratch buffer. WezTerm reports cell sizes,
and the host uses the terminal title to track the active tab. The defaults
assume bottom tabs and left/top padding of 10/8 pixels. Adjust these with
`opts.browser = { left = 10, top = 8 }`. Custom window titles, terminal
multiplexers and floating windows may interfere. Only one view per editor
is supported. Navigation persists login state and cookies in
`%LOCALAPPDATA%\htmlview.nvim\WebView2Profile` with downloads and permission
requests disabled. Narrow splits (logical width under 1100 px) auto-zoom down
to `0.7`–`1.0` to avoid horizontal scrollbars; use `+`/`=`/`-`/`0` to override
or reset. Offline mode blocks starting the browser.

For the interactive integration test, run `:luafile tests/browser_windows.lua`
in a fresh WezTerm Neovim session at the plugin root. Keep the tab active.

## Docked Chrome on Windows

Use `:Chrome https://www.youtube.com/` to open a dedicated Chrome app window
aligned with the right Neovim split. This uses the installed Chrome browser
and the chosen local profile, so the site's existing login can be used.
It does not copy Chrome credentials or import a profile into WebView2.
Closing the split closes only that dedicated window. Save edits in it before
switching pages with `o`. Chrome may store browsing history for this profile.

| Command | Behavior |
| --- | --- |
| `:ChromeProfile` | Choose a profile for this Neovim session, or follow Chrome's most recent profile |
| `:ChromeBookmarks` / `gb` | Search HTTP(S) bookmarks from all local profiles. The first group is the current profile |
| `:ChromeBookmarks!` | Open the selected bookmark in docked Chrome with the bookmark owner's profile |
| `:Chrome! https://example.org` | Open in a regular external Chrome tab |
| `:Browser! https://example.org` | Force the private WebView2 split |
| `gx` in WebView2 | Open the current page in docked Chrome |

Bookmarks are read from `Bookmarks` and `AccountBookmarks` whenever the
picker opens. Chrome manages its own cloud sync. HTMLView never writes back.
To route specific domains and their subdomains to Chrome for addresses
entered in Neovim, set the following in the plugin options.

```lua
chrome = {
  domains = { "google.com", "google.com.hk", "google.cn", "youtube.com", "youtu.be" },
},
```

In Chrome mode use `j/k`, counts, `Ctrl-d/u`, `gg/G`, `K`, `o`, `gb` and `q`.
Press `i` or click to use Chrome directly. Press `Ctrl+[` to return to
Neovim while this Chrome app has focus. If the key is already reserved,
click the Neovim winbar. Without the extension, use Chrome's Ctrl+F.
In this basic mode `yy` and `O` use the URL opened from Neovim.

### Enable Chrome page controls

1. From the plugin directory, run `dotnet build browser -c Release` and
   `./browser/install-host.ps1` in PowerShell. This registers the helper
   for the current Windows user. Repeat after moving the plugin.
2. Run `:ChromeSetup!` in Neovim to copy the extension folder path.
   Use `:ChromeSetup` to display it without touching the clipboard.
3. In the Chrome profile selected with `:ChromeProfile`, open
   `chrome://extensions`, enable Developer mode, choose **Load unpacked**
   and select `browser/extension`. Reload the extension after updates.
4. Reopen `:Chrome https://example.org/`. The window bar shows `CHROME+`
   when the extension is connected to an HTTP(S) page.

The extension requests tab metadata, HTTP(S) site access, script injection
and Native Messaging. It pairs the launcher's random ID with a local pipe.
Only the paired tab receives page commands and reports its current URL.
You can limit site access in Chrome. Protected pages, cross-origin frames
and some custom media players require direct interaction.

With `CHROME+`, use `f` to follow letter hints, `gi` to focus an input,
`/` for literal text search (up to 2,000 matches), `n/N` to cycle matches
and Esc to clear. Use `gp`, `gm`, `[v` and `]v` for media. `yy` and `O`
follow the current URL as the page changes. For a local integration test,
run `:luafile tests/chrome_extension_windows.lua` in a fresh WezTerm
Neovim session from the plugin directory.

To remove the integration, remove the extension from the Chrome profile
and run `./browser/install-host.ps1 -Uninstall` from the plugin directory.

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
