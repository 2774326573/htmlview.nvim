# htmlview.nvim

Read local HTML files, web pages, and web search results as clean GFM Markdown inside Neovim — with in-buffer link navigation, history stack, and system image viewing.

Works out of the box with `render-markdown.nvim`.

## Features

- **Clean HTML -> Markdown extraction**: Uses [`trafilatura`](https://github.com/adbar/trafilatura) when installed, automatically falling back to `beautifulsoup4` and Python's standard library `html.parser`.
- **In-buffer web browsing**: Follow Markdown links (`<CR>`) inside the same preview window with back/forward history (`<BS>` / `]h`), reload (`r`), full-body toggle (`R`), and external browser fallback (`gx`).
- **Web search (`:WebSearch`)**: Search from Neovim with Google -> Bing automatic fallback (also supports `ddg`, `wiki`, and official `GOOGLE_API_KEY` + `GOOGLE_CSE_ID`).
- **Image viewing (`:ImgView` / `gi`)**: Open local or remote images in your system image viewer (remote images are cached locally first).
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
    { "<leader>mH", function() require("htmlview").prompt() end, desc = "Browse HTML/URL as Markdown" },
    { "<leader>mi", function() require("htmlview").open_image() end, desc = "View image under cursor" },
    { "<leader>ms", function() require("htmlview").search() end, mode = { "n", "v" }, desc = "Web Search (Google -> Bing)" },
  },
  opts = {
    keymaps = false, -- managed by lazy.nvim `keys` above
  },
}
```

## Commands & Keymaps

| Command | Default Keymap | Description |
| --- | --- | --- |
| `:HtmlToMd [path\|url]` | `<leader>mh` / `<leader>mH` | Preview current buffer, local HTML file, or URL (`!` keeps full `<body>`) |
| `:WebSearch [query]` | `<leader>ms` (n/v) | Search the web (`Google -> Bing`) and preview selected result |
| `:ImgView [path\|url]` | `<leader>mi` | View local or remote image with system viewer |

Inside a preview buffer: `<CR>` follow link/image, `<BS>` back, `]h` forward, `r` reload, `R` toggle `--raw`, `s` new search, `gi` view image, `gx` open in browser, `gw` toggle wrap, `q` close.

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
