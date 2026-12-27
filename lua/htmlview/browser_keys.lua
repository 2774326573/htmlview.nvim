local M = {}
local api = vim.api
local hints = require("htmlview.hints")
local alphabet = table.concat(hints._generate_labels(14))

function M.attach(s, send, navigate, close)
  local function current()
    return api.nvim_win_is_valid(s.win) and api.nvim_get_current_win() == s.win
      and api.nvim_win_get_buf(s.win) == s.buf
  end
  local function map(key, desc, fn)
    vim.keymap.set("n", key, fn, { buffer = s.buf, desc = "Browser " .. desc, silent = true })
  end

  local function bar()
    if not api.nvim_win_is_valid(s.win) then return end
    local state = vim.b[s.buf].htmlview_browser or {}
    local mode = state.webFocused and "INPUT · Esc×2" or "NORMAL"
    local prompt = "f 链接  K 右键  o 地址  / 搜索  ? 帮助  q 关闭"
    if s.chrome then
      mode = (state.extension and "CHROME+ · " or "CHROME · ") .. s.chrome
      prompt = state.webFocused and (state.returnKey and "Ctrl+[ 返回 Neovim" or "点击窗口栏返回 Neovim")
        or (state.extension and "f 链接  / 查找  gp 播放  gb 书签  ? 帮助  q 关闭" or "j/k 滚动  K 右键  i 交互  gb 书签  ? 帮助  q 关闭")
    elseif state.audioPlaying then mode = mode .. " · AUDIO" end
    if s.prefix then
      prompt = "选择 " .. s.prefix:upper() .. "  Esc 取消"
    elseif s.cursor_mode == "visual" then
      mode = "VISUAL"
      prompt = "hjkl/方向键 扩选  y/<CR> 拷贝  v/Esc 取消"
    elseif s.cursor_mode == "cursor" then
      mode = "CURSOR"
      prompt = "hjkl/方向键 移动  <CR> 点击  v 可视  c/Esc 退出"
    elseif s.search then
      local count = state.matches or 0
      local index = count > 0 and math.max(state.match or 0, 0) or 0
      prompt = ("/%s  %d/%d  n/N"):format(s.search, index, count)
    end
    -- Treat the page URL as data, never as statusline syntax.
    vim.w[s.win].htmlview_url = vim.fn.strtrans((s.chrome and state.chromeTitle) or state.url or "Loading…")
    vim.w[s.win].htmlview_prompt = vim.fn.strtrans(prompt)
    vim.wo[s.win].winbar = "  " .. mode .. "  %<%{w:htmlview_url}%=  %{w:htmlview_prompt}  "
  end

  local function input(prompt, default, handler)
    vim.ui.input({ prompt = prompt, default = default }, function(value)
      vim.schedule(function()
        if current() and value and vim.trim(value) ~= "" then handler(vim.trim(value)) end
      end)
    end)
  end

  local function open(edit)
    local url = (vim.b[s.buf].htmlview_browser or {}).url
    input("网址或 HTML 文件  ", edit and url or "", function(value)
      if s.chrome then require("htmlview.chrome").open(value, s.chrome) else navigate(value) end
    end)
  end

  local menu_win
  local function close_menu(command_id)
    if menu_win and api.nvim_win_is_valid(menu_win) then
      pcall(api.nvim_win_close, menu_win, true)
    end
    menu_win = nil
    if command_id ~= nil then
      send("menuPick", command_id)
    end
  end

  local function open_menu(menu)
    close_menu(nil)
    if not menu or type(menu.items) ~= "table" or #menu.items == 0 then
      send("menuPick", -1)
      return
    end
    local stack = { { items = menu.items, title = menu.kind or "Menu", row = 1 } }
    local buf = api.nvim_create_buf(false, true)
    vim.bo[buf].bufhidden = "wipe"
    vim.bo[buf].modifiable = false

    local function render()
      local top = stack[#stack]
      local lines = {}
      local max_w = #top.title + 8
      for _, item in ipairs(top.items) do
        local has_children = type(item.children) == "table" and #item.children > 0
        local suffix = has_children and "  ▸" or ""
        local prefix = item.enabled == false and "× " or "  "
        local line = prefix .. (item.label or "") .. suffix
        lines[#lines + 1] = line
        max_w = math.max(max_w, vim.fn.strdisplaywidth(line) + 2)
      end
      vim.bo[buf].modifiable = true
      api.nvim_buf_set_lines(buf, 0, -1, false, lines)
      vim.bo[buf].modifiable = false
      local width = math.min(math.max(max_w, 24), math.max(24, vim.o.columns - 6))
      local height = math.min(#lines, math.max(1, vim.o.lines - 6))
      local cfg = {
        relative = "editor",
        row = math.max(1, math.floor((vim.o.lines - height) / 2)),
        col = math.max(1, math.floor((vim.o.columns - width) / 2)),
        width = width,
        height = height,
        style = "minimal",
        border = "rounded",
        title = (#stack > 1 and " h:返回  " or " ") .. top.title .. "  (hjkl / Enter / Esc) ",
        title_pos = "center",
      }
      if menu_win and api.nvim_win_is_valid(menu_win) then
        api.nvim_win_set_config(menu_win, cfg)
      else
        menu_win = api.nvim_open_win(buf, true, cfg)
        vim.wo[menu_win].cursorline = true
      end
      local row = math.min(math.max(top.row or 1, 1), #top.items)
      pcall(api.nvim_win_set_cursor, menu_win, { row, 0 })
    end

    local done = false
    local function finish(command_id)
      if done then return end
      done = true
      close_menu(command_id)
    end

    local function move(delta)
      local top = stack[#stack]
      local count = #top.items
      top.row = ((top.row - 1 + delta) % count) + 1
      pcall(api.nvim_win_set_cursor, menu_win, { top.row, 0 })
    end

    local function accept()
      local top = stack[#stack]
      local item = top.items[top.row]
      if not item or item.enabled == false then return end
      if type(item.children) == "table" and #item.children > 0 then
        stack[#stack + 1] = { items = item.children, title = item.label or "Submenu", row = 1 }
        render()
        return
      end
      finish(item.id)
    end

    local function back()
      if #stack > 1 then
        stack[#stack] = nil
        render()
      end
    end

    local mopts = { buffer = buf, silent = true, nowait = true }
    vim.keymap.set("n", "j", function() move(1) end, mopts)
    vim.keymap.set("n", "<Down>", function() move(1) end, mopts)
    vim.keymap.set("n", "k", function() move(-1) end, mopts)
    vim.keymap.set("n", "<Up>", function() move(-1) end, mopts)
    vim.keymap.set("n", "l", accept, mopts)
    vim.keymap.set("n", "<Right>", accept, mopts)
    vim.keymap.set("n", "<CR>", accept, mopts)
    vim.keymap.set("n", "h", back, mopts)
    vim.keymap.set("n", "<Left>", back, mopts)
    vim.keymap.set("n", "<Esc>", function() finish(-1) end, mopts)
    vim.keymap.set("n", "q", function() finish(-1) end, mopts)
    api.nvim_create_autocmd("BufWipeout", {
      buffer = buf, once = true, callback = function() finish(-1) end,
    })
    render()
  end

  s.update = function(event)
    if event.url then s.search = nil end
    if event.extension ~= nil then s.extension = event.extension end
    if event.promptAddress and current() then vim.schedule(function() if current() then open(true) end end) end
    if event.menu then vim.schedule(function() open_menu(event.menu) end) end
    if event.copied ~= nil then
      if event.copied > 0 then
        vim.notify(("HTMLView · 已复制 %d 个字符"):format(event.copied), vim.log.levels.INFO)
      else
        vim.notify("HTMLView · 未选中可复制文本", vim.log.levels.WARN)
      end
    end
    if event.extension ~= nil or event.chromeTitle or event.url or event.matches or event.webFocused ~= nil or event.audioPlaying ~= nil then bar() end
  end
  bar()

  for key, action in pairs({ H = "back", L = "forward", r = "reload", i = "focus", gi = "input" }) do
    map(key, action, function() send(action) end)
  end
  map("K", "context menu", function() send("context") end)
  map("gt", "网页双语翻译", function() require("htmlview.bilingual").begin(s, send, false) end)
  map("gT", "恢复原文", function() require("htmlview.bilingual").begin(s, send, true) end)
  map("gd", "下载列表", function() require("htmlview.downloads").open() end)
  map("gD", "打开下载目录", function() send("downloads") end)
  map("gp", "play/pause", function() send("media", "toggle") end)
  map("gm", "toggle media mute", function() send("media", "mute") end)
  map("[v", "seek back", function() send("media", -5 * vim.v.count1) end)
  map("]v", "seek ahead", function() send("media", 5 * vim.v.count1) end)
  map("q", "close", close)
  map("<", "move left", function() vim.cmd("wincmd H") end)
  map(">", "move right", function() vim.cmd("wincmd L") end)
  map("+", "zoom in", function() send("zoom", 0.1) end)
  map("=", "zoom in", function() send("zoom", 0.1) end)
  map("-", "zoom out", function() send("zoom", -0.1) end)
  map("0", "zoom auto/reset", function() send("zoom", "reset") end)
  local function move_cursor(dx, dy)
    local n = vim.v.count1
    send("cursor", { op = "move", dx = dx * n, dy = dy * n, select = s.cursor_mode == "visual" })
  end
  map("<Left>", "cursor left", function() move_cursor(-36, 0) end)
  map("<Right>", "cursor right", function() move_cursor(36, 0) end)
  map("<Up>", "cursor up", function() move_cursor(0, -36) end)
  map("<Down>", "cursor down", function() move_cursor(0, 36) end)
  map("c", "toggle cursor mode", function()
    if s.cursor_mode then
      s.cursor_mode = nil
      send("cursor", { op = "hide" })
    else
      s.cursor_mode = "cursor"
      send("cursor", { op = "show" })
    end
    bar()
  end)
  map("v", "toggle visual selection", function()
    if s.cursor_mode == "visual" then
      s.cursor_mode = "cursor"
      send("cursor", { op = "select_clear" })
    else
      s.cursor_mode = "visual"
      send("cursor", { op = "select_start" })
    end
    bar()
  end)
  map("y", "yank visual selection", function()
    if s.cursor_mode == "visual" then
      s.cursor_mode = "cursor"
      send("cursor", { op = "yank" })
      bar()
    end
  end)
  map("<CR>", "cursor click or yank", function()
    if s.cursor_mode == "visual" then
      s.cursor_mode = "cursor"
      send("cursor", { op = "yank" })
      bar()
    else
      send("cursor", { op = "click" })
    end
  end)
  map("o", "open URL", function() open(false) end)
  map("O", "edit URL", function() open(true) end)
  map("gh", "home", function() navigate(require("htmlview.browser").home_url()) end)
  map("gH", "history", function()
    require("htmlview.history").pick(function(url)
      if s.chrome then require("htmlview.chrome").open(url, s.chrome) else navigate(url) end
    end)
  end)
  map("gx", "open in Chrome", function() require("htmlview.chrome").current() end)
  map("?", "show help", function()
    local eng = require("htmlview.config").search_engine()
    local lines = {
      "HTMLView 图形化浏览器快捷键",
      "",
      "  [导航与滚动]",
      "  h / j / k / l     上下左右滚动页面",
      "  <C-d> / <C-u>     向下 / 向上半页",
      "  <C-f> / <C-b>     向下 / 向上整页",
      "  gg / G            回到顶部 / 滚动到底部",
      "  gz / gZ           选择滚动容器（全局/局部） / 重置为全局滚动",
      "  H / L             后退 / 前进",
      "  r                 刷新页面",
      "  gh                返回默认主页",
      "",
      "  [链接、菜单与输入]",
      "  f                 字母标签跳转（支持穿透 open shadowRoot）",
      "  o / O             输入新网址 / 编辑当前网址",
      "  i / gi            聚焦网页 / 聚焦第一个输入框",
      "  Esc×2 / Ctrl+[    从网页输入退回 Neovim（保留窗口）",
      "  Ctrl+L            从网页退回并打开地址栏",
      "  K                 弹出右键菜单（Neovim 浮窗）",
      "    菜单内: j/k 移动  l/<CR> 执行或展开  h 返回  Esc/q 取消",
      "  yy                复制当前网址",
      "",
      "  [查找、媒体与引擎]",
      "  /   n / N   Esc   页内查找 / 下一个 / 上一个 / 清除",
      "  gp / gm           播放暂停 / 静音切换",
      "  [v / ]v           后退 / 快进 5 秒（支持计数）",
      "  gs                切换搜索引擎 bing <-> google（当前: " .. eng .. "）",
      "  gb / gH / gx      Chrome 书签 / 浏览历史 / 在 Chrome 打开",
      "",
      "  [窗口与退出]",
      "  c                 开启/退出光标模式（hjkl 移动，无方向键也能用）",
      "  v                 进入/退出可视选择模式（y/<CR> 拷贝到系统剪贴板）",
      "  ↑ / ↓ / ← / →     移动虚拟光标（支持数字前缀加速），<CR> 点击光标位置",
      "  < / >             将浏览器移到左侧 / 右侧（同 <C-w>H / <C-w>L）",
      "  + / =  -  0       放大 / 缩小 / 恢复自动缩放",
      "  ?                 显示 / 关闭本帮助",
      "  gt / gT           离线双语翻译 / 恢复原文（右键翻译选区）",
      "  gd / gD           下载列表 / 打开系统下载目录",
      "  q                 关闭浏览器并清理分屏窗口",
    }
    local buf = api.nvim_create_buf(false, true)
    vim.bo[buf].bufhidden = "wipe"
    api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].modifiable = false
    local width = math.min(68, math.max(36, vim.o.columns - 6))
    local height = math.min(#lines, math.max(8, vim.o.lines - 6))
    local win = api.nvim_open_win(buf, true, {
      relative = "editor",
      row = math.max(1, math.floor((vim.o.lines - height) / 2)),
      col = math.max(1, math.floor((vim.o.columns - width) / 2)),
      width = width,
      height = height,
      style = "minimal",
      border = "rounded",
      title = " HTMLView 帮助  (q / Esc / ? 关闭) ",
      title_pos = "center",
    })
    vim.wo[win].cursorline = false
    local function close_help()
      if api.nvim_win_is_valid(win) then pcall(api.nvim_win_close, win, true) end
    end
    for _, key in ipairs({ "q", "<Esc>", "?" }) do
      vim.keymap.set("n", key, close_help, { buffer = buf, silent = true, nowait = true })
    end
  end)
  map("gs", "toggle search engine", function()
    local next_eng = require("htmlview.config").toggle_search_engine()
    vim.notify("HTMLView · Search engine: " .. next_eng, vim.log.levels.INFO)
  end)
  map("gb", "Chrome bookmarks", function() require("htmlview.chrome").pick(false) end)
  map("yy", "copy URL", function()
    local url = (vim.b[s.buf].htmlview_browser or {}).url
    if not url then return end
    vim.fn.setreg(vim.v.register, url)
    if vim.v.register == '"' and vim.fn.has("clipboard") == 1 then vim.fn.setreg("+", url) end
    vim.notify(s.chrome and not s.extension and "HTMLView · 已复制投屏初始网址" or "HTMLView · 已复制网址")
  end)

  local motions = {
    h = {-64,0}, j = {0,64}, k = {0,-64}, l = {64,0},
    ["<C-d>"] = {0,0,0.5}, ["<C-u>"] = {0,0,-0.5},
    ["<C-f>"] = {0,0,1}, ["<C-b>"] = {0,0,-1},
    gg = {0,0,0,"top"}, G = {0,0,0,"bottom"},
  }
  for key, delta in pairs(motions) do
    map(key, "scroll " .. key, function()
      if s.cursor_mode and (key == "h" or key == "j" or key == "k" or key == "l") then
        local dx = (key == "l" and 28) or (key == "h" and -28) or 0
        local dy = (key == "j" and 28) or (key == "k" and -28) or 0
        move_cursor(dx, dy)
        return
      end
      local n = vim.v.count1
      send("scroll", { x = n * delta[1], y = n * delta[2], pages = n * (delta[3] or 0), edge = delta[4] })
    end)
  end

  map("/", "find", function()
    if s.chrome and not s.extension then return vim.notify("请按 i 进入 Chrome，再按 Ctrl+F 查找") end
    input("页内查找  ", "", function(term)
      s.search = term
      bar()
      send("find", term)
    end)
  end)
  for key, action in pairs({ n = "next", N = "previous" }) do
    map(key, action .. " match", function() if s.search then send(action) end end)
  end
  map("<Esc>", "clear find or exit cursor/visual", function()
    if s.cursor_mode == "visual" then
      s.cursor_mode = "cursor"
      send("cursor", { op = "select_clear" })
      bar()
      return
    end
    if s.cursor_mode == "cursor" then
      s.cursor_mode = nil
      send("cursor", { op = "hide" })
      bar()
      return
    end
    s.search = nil
    send("clear")
    bar()
  end)

  local function pick_overlay(scan_action, pick_action, empty_msg)
    if s.chrome and not s.extension then return vim.notify("Chrome 扩展尚未连接，请运行 :ChromeSetup 查看安装说明") end
    local request = send(scan_action, alphabet)
    if not request then return end
    local state
    local ok = vim.wait(1500, function()
      if not current() then return true end
      state = vim.b[s.buf].htmlview_browser or {}
      return state.response == request
    end, 10)
    if not current() or not ok or not state.hints or state.hints == 0 then
      send("cancel")
      if current() then vim.notify("HTMLView · " .. empty_msg) end
      return
    end
    local labels = hints._generate_labels(state.hints)
    local picked
    s.prefix = ""
    while current() do
      bar()
      vim.cmd("redraw")
      local read, char = pcall(vim.fn.getcharstr)
      if not read or not char then break end
      if char == "\8" or char == "\127" or char == vim.keycode("<BS>") then
        s.prefix = s.prefix:sub(1, -2)
      elseif alphabet:find(char:lower(), 1, true) then
        s.prefix = s.prefix .. char:lower()
      else
        break
      end
      if vim.tbl_contains(labels, s.prefix) then picked = s.prefix; break end
      if not vim.iter(labels):any(function(label) return vim.startswith(label, s.prefix) end) then break end
      send("prefix", s.prefix)
    end
    s.prefix = nil
    bar()
    send(picked and pick_action or "cancel", picked)
  end

  map("f", "follow hint", function()
    pick_overlay("hints", "pick", "当前视口没有可选元素")
  end)

  map("gz", "select scroll target", function()
    pick_overlay("scrollTargets", "pickScroll", "当前页面没有可滚动容器")
  end)

  map("gZ", "reset scroll to global", function()
    send("resetScroll")
    vim.notify("HTMLView · 已切换为全局主页面滚动", vim.log.levels.INFO)
  end)
end

return M
