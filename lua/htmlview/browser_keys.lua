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
    local mode = state.webFocused and "INPUT · Esc" or "NORMAL"
    local prompt = "f 链接  K 右键  o 地址  / 搜索  q 关闭"
    if s.chrome then
      mode = (state.extension and "CHROME+ · " or "CHROME · ") .. s.chrome
      prompt = state.webFocused and (state.returnKey and "Ctrl+[ 返回 Neovim" or "点击窗口栏返回 Neovim")
        or (state.extension and "f 链接  / 查找  gp 播放  gb 书签  q 关闭" or "j/k 滚动  K 右键  i 交互  gb 书签  q 关闭")
    elseif state.audioPlaying then mode = mode .. " · AUDIO" end
    if s.prefix then
      prompt = "选择 " .. s.prefix:upper() .. "  Esc 取消"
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

  s.update = function(event)
    if event.url then s.search = nil end
    if event.extension ~= nil then s.extension = event.extension end
    if event.promptAddress and current() then vim.schedule(function() if current() then open(true) end end) end
    if event.extension ~= nil or event.chromeTitle or event.url or event.matches or event.webFocused ~= nil or event.audioPlaying ~= nil then bar() end
  end
  bar()

  for key, action in pairs({ H = "back", L = "forward", r = "reload", i = "focus", gi = "input" }) do
    map(key, action, function() send(action) end)
  end
  map("K", "context menu", function() send("context") end)
  map("gp", "play/pause", function() send("media", "toggle") end)
  map("gm", "toggle media mute", function() send("media", "mute") end)
  map("[v", "seek back", function() send("media", -5 * vim.v.count1) end)
  map("]v", "seek ahead", function() send("media", 5 * vim.v.count1) end)
  map("q", "close", close)
  map("o", "open URL", function() open(false) end)
  map("O", "edit URL", function() open(true) end)
  map("gh", "home", function() navigate("") end)
  map("gx", "open in Chrome", function() require("htmlview.chrome").current() end)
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
  map("<Esc>", "clear find", function()
    s.search = nil
    send("clear")
    bar()
  end)

  map("f", "follow hint", function()
    if s.chrome and not s.extension then return vim.notify("Chrome 扩展尚未连接，请运行 :ChromeSetup 查看安装说明") end
    local request = send("hints", alphabet)
    if not request then return end
    local state
    local ok = vim.wait(1500, function()
      if not current() then return true end
      state = vim.b[s.buf].htmlview_browser or {}
      return state.response == request
    end, 10)
    if not current() or not ok or not state.hints or state.hints == 0 then
      send("cancel")
      if current() then vim.notify("HTMLView · 当前视口没有可选元素") end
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
    send(picked and "pick" or "cancel", picked)
  end)
end

return M
