# htmlview.nvim

A lightweight, **Vimium-style Markdown web browser & HTML reader** inside Neovim.

Works out of the box with `render-markdown.nvim`.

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
  cmd = { "HtmlToMd", "WebSearch", "ImgView" },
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

## Health Check & Tests

```vim
:checkhealth htmlview
```

```bash
python -m unittest -v tests/test_html_to_md.py
nvim --headless -u NONE --cmd "set rtp^=." -l tests/htmlview_smoke.lua
```

## License

MIT
