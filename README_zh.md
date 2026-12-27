# htmlview.nvim

[English](README.md) | [简体中文](README_zh.md)

轻量级、**Vimium 风格的 Neovim 网页浏览器与 HTML 阅读器**——同时支持 **Windows + WezTerm 内嵌 WebView2 图形化浏览器**（持久登录态、虚拟光标、可视选择拷贝、窄屏自动缩放）与 **Markdown 预览浏览器**（开箱兼容 `render-markdown.nvim`）。

![左侧 Lua 代码、右侧 HTMLView WebView2 演示页与黄色字母标签跳转](doc/images/htmlview-neovim-split.png)

*在 Windows 本地 WezTerm 中运行 `:Browser` 打开内嵌浏览器，按 `f` 显示链接、按钮与输入框的字母跳转标签。*

## 核心特性

- **内嵌 WebView2 图形化浏览器（Windows + WezTerm）**：
  - **持久登录态与 Cookie**：固定保存在 `%LOCALAPPDATA%\htmlview.nvim\webview-profile`，Google、YouTube、B 站等站点跨会话免重复登录
  - **虚拟光标（`c` / 方向键）**：移动时通过 CDP 派发平滑的 `mouseMoved` 事件，支持触发 B 站/YouTube 播放器控制栏与悬停下拉菜单
  - **可视选择拷贝（`v`）**：用 `hjkl` / 方向键在网页上扩选文字，按 `<CR>` 或 `y` 拷贝到系统剪贴板
  - **窄屏自动缩放**：逻辑宽度 `< 1100px` 时自动按比例缩放（`0.7`–`1.0`），避免横向滚动条；支持 `+` / `=` / `-` / `0` 手动调节或恢复自动
  - **无冲突移窗（`<` / `>`）**与一键显示/隐藏（`toggle()`）
  - **滚动容器选择（`gz` / `gZ`）**：适配带局部滚动面板的应用型网页
  - **持久化浏览历史（`gH` / `:BrowserHistory`）**与热重开
  - **浮窗遮挡自动隐藏**：避免原生 WebView2 盖住 Neovim 浮窗（picker、`which-key`、帮助面板等）
- **Vimium 风格 Markdown 预览（`:HtmlToMd` / `:WebSearch`）**：
  - 100% 原生 Neovim buffer 体验（真实光标、可视模式、文本对象、搜索与插件全兼容）
  - 字母标签跳转（`f` / `F`）、历史（`H` / `L`）、Omnibox（`o` / `O`）、书签（`b` / `m`）、看图（`:ImgView` / `gi`）
  - 正文提取顺序：`trafilatura` → `beautifulsoup4` → Python 标准库 `html.parser`
- **可选停靠 Chrome 模式（`:Chrome`）**：
  - 将专用 Chrome `--app=` 窗口对齐到 Neovim 分屏，复用本机 Chrome 配置与书签（`gb` / `:ChromeBookmarks`）
  - 可选安装 Native Messaging 扩展（`browser/extension`）启用 `CHROME+` 页面控制
- **搜索引擎切换（`:SearchEngine`）**：
  - 支持 `auto`、`bing`、`google`、`ddg`、`wiki`（`:SearchEngine!` 弹出选择器）
- **离线安全**：
  - 尊重 `NVIM_OFFLINE=1` 或自定义 `offline` 回调函数

## 环境要求

- Neovim 0.10+（图形化浏览器推荐 0.13）
- Python 3.8+（推荐安装 `pip install trafilatura beautifulsoup4`）
- **仅内嵌 WebView2 浏览器需要（Windows）**：
  - 本地 WezTerm GUI 会话
  - Microsoft Edge WebView2 Runtime
  - .NET 10 SDK（仅修改源码重新编译 `browser/` 时需要；仓库已自带预编译产物 `browser/bin/Release/net10.0-windows/`）

## 安装配置（`lazy.nvim`）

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
    { "<leader>mo", function() require("htmlview.browser").open() end, desc = "打开浏览器（首页 / 恢复上次页面）" },
    { "<leader>mt", function() require("htmlview.browser").toggle() end, desc = "切换显示 / 隐藏浏览器" },
    { "<leader>mr", function() require("htmlview.history").pick(function(url) require("htmlview.browser").open(url) end) end, desc = "打开浏览历史记录" },
    { "<leader>mH", function() require("htmlview").omnibox() end, desc = "Omnibox 地址栏 / 搜索" },
    { "<leader>mi", function() require("htmlview").open_image() end, desc = "查看光标下图片" },
    { "<leader>ms", function() require("htmlview").search() end, mode = { "n", "v" }, desc = "Web 搜索" },
    { "<leader>me", "<cmd>SearchEngine!<cr>", desc = "选择默认搜索引擎" },
  },
  opts = {
    offline = false,
    chrome = {
      -- 置空后所有网页统一在内嵌 WebView2 浏览器中打开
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
    keymaps = false, -- 由上面的 lazy.nvim `keys` 管理
  },
}
```

## 内嵌 WebView2 浏览器（Windows / WezTerm）

如需从源码重新编译：

```powershell
dotnet build browser -c Release
```

常用命令：
- `:Browser`：在右侧分屏打开首页（或恢复热会话）。
- `:Browser https://neovim.io`、`:Browser http://localhost:3000`、`:Browser ./index.html`：复用该分屏打开网址或本地 HTML。
- `:BrowserHistory`：打开持久化浏览历史选择器。
- `:Browser!`：即使域名在 `chrome.domains` 中，也强制使用内嵌 WebView2。

### 快捷键（浏览器分屏 Normal 模式）

| 快捷键 | 功能 |
| --- | --- |
| `o`, `O` | 输入新网址/本地文件，或编辑当前网址 |
| `h j k l`, `gg`, `G` | 上下左右滚动（支持数字前缀），或跳到顶部 / 底部 |
| `Ctrl-d/u`, `Ctrl-f/b` | 向下/向上半页、整页滚动 |
| `gz`, `gZ` | 选择滚动容器（全局/局部）或重置为全局滚动 |
| `c` | 开启/退出光标模式（`CURSOR`），无方向键也能用 `hjkl` 移动虚拟光标 |
| `↑ ↓ ← →`, `<CR>` | 移动虚拟光标（支持数字前缀与平滑 CDP `mouseMoved` 悬停），点击或聚焦输入框 |
| `v`, `<CR>` / `y` | 进入可视选择模式（`VISUAL`，蓝色光标），`hjkl`/方向键扩选并拷贝到系统剪贴板 |
| `f` | 字母标签跳转（链接、按钮、输入框），`Esc` 取消 |
| `K` | 弹出页面右键菜单（Neovim 浮窗，`hjkl`/`<CR>`/`Esc` 操作） |
| `/`, `n`, `N`, `Esc` | 页内查找 / 下一个 / 上一个 / 清除高亮 |
| `H`, `L`, `r`, `gh`, `gH` | 后退、前进、刷新、主页、浏览历史（`:BrowserHistory`） |
| `<`, `>` | 将浏览器分屏移到左侧 / 右侧（同 `<C-w>H` / `<C-w>L`） |
| `+` / `=`, `-`, `0` | 放大、缩小、恢复窄屏自动缩放 |
| `gs` | 切换搜索引擎（`bing` ↔ `google`） |
| `gb`, `gx` | 打开 Chrome 书签 / 在停靠 Chrome 中打开当前页 |
| `yy` | 复制当前网址 |
| `gi`, `i` | 聚焦第一个可见输入框 / 把键盘控制权交给网页 |
| `gt` / `gT` | 使用本机 qtranslate 的 CTranslate2 引擎进行英中双语阅读 / 恢复原文。选中文字后可右键翻译。每次最多处理 500 段，空闲 60 秒或总计 10 分钟后停止检查新增内容 |
| `gd` | 查看本次会话最近 100 个下载，Enter 打开所在目录，y 复制路径，q 或 Esc 关闭 |
| `gD` | 打开系统下载目录。下载时可另选位置 |
| `Esc×2`, `Ctrl-[` | 从网页输入退回 Neovim（或在 `VISUAL`/`CURSOR` 模式下逐级退出）；`Ctrl-L` 编辑地址栏 |
| `gp`, `gm`, `[v`, `]v` | 播放/暂停媒体、静音切换、后退/快进 5 秒（支持数字前缀） |
| `?`, `q` | 显示帮助浮窗 / 关闭浏览器分屏 |

> **提示**：由于 `yy` 用于复制当前网址，在 `VISUAL` 模式下按 `y` 会等待 `timeoutlen`；推荐直接按 **`<CR>`** 立即拷贝。

### 说明与限制

- 登录态与 Cookie 持久保存于 `%LOCALAPPDATA%\htmlview.nvim\webview-profile`，下载前弹出保存对话框，权限请求仍默认拒绝。
- 分屏逻辑宽度 `< 1100px` 时会自动将 `ZoomFactor` 缩放到 `0.7`–`1.0`；可用 `+`/`=`/`-` 手动调整，按 `0` 恢复自动缩放。
- 每个 Neovim 实例仅支持一个内嵌浏览器分屏。WezTerm 默认边距为 `left = 10, top = 8` 像素，可通过 `opts.browser = { left = 10, top = 8 }` 调整。
- 当 Neovim 浮窗与浏览器区域重叠时，WebView2 会自动隐藏避免遮挡界面。

## Markdown 预览模式

如果你希望 **100% 原生 Neovim 操作**（真实光标、`v`/`V` 可视选择、文本对象、所有插件）：

- `:HtmlToMd [path|url]` 将当前缓冲区、本地 HTML 或网页抓取为只读 Markdown 预览（`:HtmlToMd!` 保留完整 `<body>`）。
- `:WebSearch [query]` 将搜索结果渲染为可导航的 Markdown 页面。
- 预览窗常用键：`f`/`F` 字母跳转、`H`/`L` 历史、`o`/`O` 地址栏、`b`/`m` 书签、`d`/`u` 半页滚动、`yy` 复制网址、`<Tab>`/`<S-Tab>` 跳链接、`<CR>` 打开、`gi` 看图、`gx` 外部浏览器、`R` 切换原文模式、`q`/`x` 关闭。

## 停靠 Chrome 模式（可选，Windows）

使用 `:Chrome https://example.org` 可将专用 Chrome `--app=` 窗口对齐到 Neovim 分屏，复用现有 Chrome 登录态。

| 命令 | 说明 |
| --- | --- |
| `:ChromeProfile` | 为当前 Neovim 会话选择 Chrome 配置 |
| `:ChromeBookmarks` / `gb` | 搜索本机所有 Chrome 配置中的 HTTP(S) 书签（`!` 强制在停靠 Chrome 中打开） |
| `:Chrome! https://example.org` | 在普通外部 Chrome 标签页中打开 |
| `:Browser! https://example.org` | 强制使用内嵌 WebView2 打开 |
| `gx`（WebView2 中） | 在停靠 Chrome 中打开当前页 |

### 启用 `CHROME+` 扩展控制

1. 在插件目录运行：
   ```powershell
   dotnet build browser -c Release
   powershell -ExecutionPolicy Bypass -File .\browser\install-host.ps1
   ```
2. 在 Neovim 执行 `:ChromeSetup!` 复制 `browser\extension` 目录。
3. 在 Chrome 打开 `chrome://extensions`，开启**开发者模式**，点击**加载已解压的扩展程序**，选择 `browser\extension`。
4. 重新打开 `:Chrome https://example.org`，窗口栏显示 `CHROME+` 即已连接。

卸载 Native Messaging Host：

```powershell
powershell -ExecutionPolicy Bypass -File .\browser\install-host.ps1 -Uninstall
```

## 命令一览

- `:Browser [url|file]` / `:Browser!` — 打开内嵌 WebView2 浏览器
- `:BrowserHistory` — 打开持久化浏览历史
- `:Chrome [url]` / `:Chrome!` — 打开停靠或外部 Chrome
- `:ChromeSetup[!]` — 显示（或复制）扩展目录路径
- `:ChromeProfile` — 选择 Chrome 用户配置
- `:ChromeBookmarks[!]` — 浏览 Chrome 书签
- `:SearchEngine[!] [auto|bing|google|ddg|wiki]` — 切换、设置或弹窗选择默认搜索引擎
- `:HtmlToMd[!] [path|url]` — HTML 转 Markdown 预览
- `:WebSearch [query]` — 网页搜索
- `:ImgView [path|url]` — 调用系统看图器查看图片
- `:HtmlCookieSet` / `:HtmlCookieList` / `:HtmlCookieClear` — 管理 Markdown 抓取使用的本地 Cookie

## 健康检查与测试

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
