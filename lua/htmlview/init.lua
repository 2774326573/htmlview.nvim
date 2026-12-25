-- htmlview.nvim: Vimium-style Markdown web browser & HTML reader for Neovim,
-- with link hints (f/F), omnibox (o/O), history (H/L), search results page,
-- persistent bookmarks (b/m), and image viewing (gi/:ImgView).
local bookmarks = require("htmlview.bookmarks")
local config = require("htmlview.config")
local cookies = require("htmlview.cookies")
local hints = require("htmlview.hints")

local M = {}

local IMAGE_EXTS = {
  png = true,
  jpg = true,
  jpeg = true,
  gif = true,
  webp = true,
  bmp = true,
  svg = true,
  ico = true,
  avif = true,
}

M._script = nil
M._python = nil

function M._plugin_root()
  local here = debug.getinfo(1, "S").source:sub(2)
  -- lua/htmlview/init.lua -> plugin root
  return vim.fs.normalize(vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(here))))
end

function M._script_path()
  if M._script then
    return M._script
  end
  M._script = vim.fs.normalize(M._plugin_root() .. "/scripts/html_to_md.py")
  return M._script
end

local function is_embedded_python(path)
  local lower = tostring(path or ""):lower()
  return lower:find("libreoffice", 1, true) ~= nil
    or lower:find("openoffice", 1, true) ~= nil
    or lower:find("msys", 1, true) ~= nil
end

local function iter_path_pythons()
  local is_win = vim.fn.has("win32") == 1 or vim.fn.has("win64") == 1
  local sep = is_win and ";" or ":"
  local names = is_win and { "python.exe", "python3.exe" } or { "python3", "python" }
  local seen = {}
  local found = {}

  local function add(p)
    if not p or p == "" then
      return
    end
    local norm = vim.fs.normalize(p)
    local key = is_win and norm:lower() or norm
    if seen[key] then
      return
    end
    if vim.fn.executable(norm) == 1 then
      seen[key] = true
      table.insert(found, norm)
    end
  end

  local raw_path = vim.env.PATH or ""
  for dir in raw_path:gmatch("[^" .. sep .. "]+") do
    dir = vim.trim(dir):gsub('^"(.*)"$', "%1")
    if dir ~= "" then
      for _, name in ipairs(names) do
        add(dir .. "/" .. name)
      end
    end
  end

  if is_win then
    local local_app = vim.env.LOCALAPPDATA
    if local_app and local_app ~= "" then
      for _, p in ipairs(vim.fn.glob(local_app .. "/Python/*/python.exe", false, true)) do
        add(p)
      end
      for _, p in ipairs(vim.fn.glob(local_app .. "/Programs/Python/Python*/python.exe", false, true)) do
        add(p)
      end
      add(local_app .. "/Microsoft/WindowsApps/python.exe")
    end
  end

  return found
end

function M._python_exe()
  local cfg = config.get()
  if cfg.python and cfg.python ~= "" and vim.fn.executable(cfg.python) == 1 then
    return vim.fs.normalize(cfg.python)
  end

  local env_py = vim.env.NVIM_PYTHON
  if env_py and env_py ~= "" and vim.fn.executable(env_py) == 1 then
    return vim.fs.normalize(env_py)
  end

  if M._python and vim.fn.executable(M._python) == 1 then
    return M._python
  end

  local fallback = nil
  for _, cand in ipairs(iter_path_pythons()) do
    if not is_embedded_python(cand) then
      M._python = cand
      return cand
    end
    fallback = fallback or cand
  end

  for _, name in ipairs({ "python3", "python" }) do
    local p = vim.fn.exepath(name)
    if p ~= "" then
      local norm = vim.fs.normalize(p)
      if not is_embedded_python(norm) then
        M._python = norm
        return norm
      end
      fallback = fallback or norm
    end
  end

  return fallback or "python"
end

local function is_url(s)
  return type(s) == "string" and s:match("^https?://") ~= nil
end

local function is_image_target(target)
  local clean = tostring(target or ""):gsub("[?#].*$", "")
  local ext = clean:match("%.([%a%d]+)$")
  return ext ~= nil and IMAGE_EXTS[ext:lower()] == true
end

local function extract_host(url)
  return tostring(url or ""):match("^https?://([^/]+)") or ""
end

local function sanitize_title(label)
  local s = tostring(label or "preview"):gsub("[\r\n]+", " "):gsub("^%s+", ""):gsub("%s+$", "")
  if #s > 80 then
    s = s:sub(1, 77) .. "..."
  end
  return s ~= "" and s or "preview"
end

local function escape_winbar(s)
  return tostring(s or ""):gsub("%%", "%%%%")
end

---Classify omnibox input into url, file, or web search.
---@param input string
---@return { kind: "url"|"file"|"search", value: string }
function M._classify_omnibox(input)
  local s = vim.trim(tostring(input or ""))
  if is_url(s) then
    return { kind = "url", value = s }
  end
  if s:sub(1, 2) == "//" then
    return { kind = "url", value = "https:" .. s }
  end
  local expanded = vim.fs.normalize(vim.fn.expand(s))
  if expanded ~= "" and vim.fn.filereadable(expanded) == 1 then
    return { kind = "file", value = expanded }
  end
  -- Bare domain like "neovim.io" or "en.wikipedia.org/wiki/Qt"
  if not s:find("%s") and s:match("^[%w%-]+%.[%a][%w%-]+") then
    return { kind = "url", value = "https://" .. s }
  end
  return { kind = "search", value = s }
end

---Resolve a relative link target against a base URL or local file path.
---@param target string
---@param base? string
---@return string
function M._resolve_target(target, base)
  target = vim.trim(tostring(target or "")):gsub("^<", ""):gsub(">$", "")
  if target == "" or is_url(target) then
    return target
  end
  if target:sub(1, 2) == "//" then
    return "https:" .. target
  end
  if not base or base == "" then
    return target
  end
  if is_url(base) then
    local scheme, host = base:match("^(https?://)([^/]+)")
    if not scheme or not host then
      return target
    end
    if target:sub(1, 1) == "/" then
      return scheme .. host .. target
    end
    local dir = base:gsub("[?#].*$", ""):match("^(https?://.*/)") or (scheme .. host .. "/")
    return dir .. target
  end
  local expanded = vim.fs.normalize(vim.fn.expand(target))
  if expanded:match("^%a:/") or expanded:sub(1, 1) == "/" then
    return expanded
  end
  local base_dir = vim.fn.fnamemodify(base, ":p:h")
  return vim.fs.normalize(base_dir .. "/" .. target)
end

---Extract all Markdown images, Markdown links, and bare URLs on a line.
---@param line string
---@return { s: integer, e: integer, target: string, is_image: boolean }[]
function M._extract_all_links(line)
  if type(line) ~= "string" or line == "" then
    return {}
  end
  local matches = {}

  local pos = 1
  while true do
    local s, e, bang, _, dest = line:find("(!?)%[([^%]]*)%]%(([^%)%s]+)[^%)]*%)", pos)
    if not s then
      break
    end
    table.insert(matches, {
      s = s,
      e = e,
      target = dest,
      is_image = (bang == "!") or is_image_target(dest),
    })
    pos = e + 1
  end

  pos = 1
  while true do
    local s, e, url = line:find("(https?://[^%s%)%]%>\"']+)", pos)
    if not s then
      break
    end
    local covered = false
    for _, m in ipairs(matches) do
      if s >= m.s and e <= m.e then
        covered = true
        break
      end
    end
    if not covered then
      url = url:gsub("[.,;:!?]+$", "")
      table.insert(matches, {
        s = s,
        e = e,
        target = url,
        is_image = is_image_target(url),
      })
    end
    pos = e + 1
  end

  table.sort(matches, function(a, b)
    return a.s < b.s
  end)
  return matches
end

---Extract Markdown image, Markdown link, or bare URL at/on a line.
---@param line string
---@param col? integer 1-based cursor column
---@return { target: string, is_image: boolean }|nil
function M._extract_link_at(line, col)
  local matches = M._extract_all_links(line)
  if #matches == 0 then
    return nil
  end
  col = col or 1
  for _, m in ipairs(matches) do
    if col >= m.s and col <= m.e then
      return { target = m.target, is_image = m.is_image }
    end
  end
  return { target = matches[1].target, is_image = matches[1].is_image }
end

local function current_state(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  local ok, state = pcall(function()
    return vim.b[buf].htmlview_state
  end)
  if ok and type(state) == "table" and type(state.history) == "table" then
    return state
  end
  return nil
end

local function current_entry(buf)
  local state = current_state(buf)
  if not state then
    return nil
  end
  return state.history[state.index]
end

local function is_windows()
  return vim.fn.has("win32") == 1 or vim.fn.has("win64") == 1
end

local function open_external(target)
  local open_target = tostring(target or "")
  if is_windows() and not is_url(open_target) then
    open_target = open_target:gsub("/", "\\")
  end
  if vim.ui and vim.ui.open then
    local ok, sys_or_err, open_err = pcall(vim.ui.open, open_target)
    if not ok then
      vim.notify("htmlview: 无法打开外部程序: " .. tostring(sys_or_err), vim.log.levels.ERROR)
      return false
    end
    if open_err then
      vim.notify("htmlview: 无法打开外部程序: " .. tostring(open_err), vim.log.levels.ERROR)
      return false
    end
    return true
  end
  vim.notify("htmlview: 当前 Neovim 不支持 vim.ui.open", vim.log.levels.WARN)
  return false
end

local function update_winbar(win, entry, state)
  if not (win and vim.api.nvim_win_is_valid(win)) then
    return
  end
  local can_back = state and state.index > 1
  local can_fwd = state and state.index < #state.history
  local nav = (can_back and "←" or "·") .. " " .. (can_fwd and "→" or "·")
  local star = (entry.target and entry.target ~= "" and bookmarks.has(entry.target)) and " ★" or ""
  local loc = entry.target ~= "" and entry.target or entry.title
  if #loc > 72 then
    loc = loc:sub(1, 69) .. "..."
  end
  local pos_str = state and string.format("(%d/%d)", state.index, #state.history) or ""
  local mode_str = entry.raw and " [raw]" or ""
  local bar = string.format(
    " [%s]%s  %s  %s%s  | f:links H/L:hist o:open b/m:bm yy:copy q:close",
    nav,
    star,
    escape_winbar(loc),
    pos_str,
    mode_str
  )
  pcall(function()
    vim.wo[win].winbar = bar
  end)
end

---Jump cursor to the next or previous link in the preview buffer.
---@param dir 1|-1
function M.jump_link(dir)
  local win = vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_win_get_buf(win)
  local cur = vim.api.nvim_win_get_cursor(win)
  local cur_row, cur_col = cur[1], cur[2] + 1
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local all = {}
  for row, line in ipairs(lines) do
    for _, m in ipairs(M._extract_all_links(line)) do
      table.insert(all, { row = row, col = m.s })
    end
  end
  if #all == 0 then
    vim.notify("htmlview: 当前页面没有链接", vim.log.levels.INFO)
    return
  end
  if dir > 0 then
    for _, item in ipairs(all) do
      if item.row > cur_row or (item.row == cur_row and item.col > cur_col) then
        vim.api.nvim_win_set_cursor(win, { item.row, math.max(0, item.col - 1) })
        return
      end
    end
    vim.api.nvim_win_set_cursor(win, { all[1].row, math.max(0, all[1].col - 1) })
  else
    for i = #all, 1, -1 do
      local item = all[i]
      if item.row < cur_row or (item.row == cur_row and item.col < cur_col) then
        vim.api.nvim_win_set_cursor(win, { item.row, math.max(0, item.col - 1) })
        return
      end
    end
    vim.api.nvim_win_set_cursor(win, { all[#all].row, math.max(0, all[#all].col - 1) })
  end
end

local function set_preview_keymaps(buf)
  local opts = { buffer = buf, silent = true }

  -- Vimium-style navigation
  vim.keymap.set("n", "f", function()
    M.hints({ new_split = false })
  end, vim.tbl_extend("force", opts, { desc = "Link Hints（当前页打开）" }))

  vim.keymap.set("n", "F", function()
    M.hints({ new_split = true })
  end, vim.tbl_extend("force", opts, { desc = "Link Hints（新分屏打开）" }))

  vim.keymap.set("n", "H", function()
    M.back()
  end, vim.tbl_extend("force", opts, { desc = "后退上一页 (Vimium)" }))

  vim.keymap.set("n", "L", function()
    M.forward()
  end, vim.tbl_extend("force", opts, { desc = "前进下一页 (Vimium)" }))

  vim.keymap.set("n", "<BS>", function()
    M.back()
  end, vim.tbl_extend("force", opts, { desc = "后退上一页" }))

  vim.keymap.set("n", "]h", function()
    M.forward()
  end, vim.tbl_extend("force", opts, { desc = "前进下一页" }))

  vim.keymap.set("n", "o", function()
    M.omnibox({ new_split = false })
  end, vim.tbl_extend("force", opts, { desc = "地址栏/搜索（当前页打开）" }))

  vim.keymap.set("n", "O", function()
    M.omnibox({ new_split = true })
  end, vim.tbl_extend("force", opts, { desc = "地址栏/搜索（新分屏打开）" }))

  vim.keymap.set("n", "d", "<C-d>", vim.tbl_extend("force", opts, { desc = "向下翻半页 (Vimium)" }))
  vim.keymap.set("n", "u", "<C-u>", vim.tbl_extend("force", opts, { desc = "向上翻半页 (Vimium)" }))

  vim.keymap.set("n", "yy", function()
    M.yank_url()
  end, vim.tbl_extend("force", opts, { desc = "复制当前页 URL (Vimium)" }))

  vim.keymap.set("n", "b", function()
    M.open_bookmarks()
  end, vim.tbl_extend("force", opts, { desc = "打开书签页 (Vimium)" }))

  vim.keymap.set("n", "m", function()
    M.toggle_bookmark()
  end, vim.tbl_extend("force", opts, { desc = "收藏 / 取消收藏当前页" }))

  vim.keymap.set("n", "r", function()
    M.reload()
  end, vim.tbl_extend("force", opts, { desc = "刷新当前页" }))

  vim.keymap.set("n", "R", function()
    M.toggle_raw()
  end, vim.tbl_extend("force", opts, { desc = "切换正文去噪 / 完整 body 模式" }))

  vim.keymap.set("n", "<CR>", function()
    M.follow_link()
  end, vim.tbl_extend("force", opts, { desc = "打开光标下链接或图片" }))

  vim.keymap.set("n", "<Tab>", function()
    M.jump_link(1)
  end, vim.tbl_extend("force", opts, { desc = "跳到下一个链接" }))

  vim.keymap.set("n", "<S-Tab>", function()
    M.jump_link(-1)
  end, vim.tbl_extend("force", opts, { desc = "跳到上一个链接" }))

  vim.keymap.set("n", "gi", function()
    M.open_image()
  end, vim.tbl_extend("force", opts, { desc = "查看光标下图片" }))

  vim.keymap.set("n", "s", function()
    M.search()
  end, vim.tbl_extend("force", opts, { desc = "发起新的 Web 搜索" }))

  vim.keymap.set("n", "gx", function()
    local line = vim.api.nvim_get_current_line()
    local col = vim.api.nvim_win_get_cursor(0)[2] + 1
    local entry = current_entry(buf)
    local base = entry and entry.target or ""
    local found = M._extract_link_at(line, col)
    local target = found and M._resolve_target(found.target, base) or base
    if target == "" then
      vim.notify("htmlview: 当前页没有可外部打开的 URL 或路径", vim.log.levels.WARN)
      return
    end
    open_external(target)
  end, vim.tbl_extend("force", opts, { desc = "用外部浏览器打开当前页或链接" }))

  vim.keymap.set("n", "gw", function()
    vim.wo.wrap = not vim.wo.wrap
  end, vim.tbl_extend("force", opts, { desc = "切换自动换行" }))

  vim.keymap.set("n", "x", "<cmd>close<cr>", vim.tbl_extend("force", opts, { desc = "关闭浏览页 (Vimium)" }))
  vim.keymap.set("n", "q", "<cmd>close<cr>", vim.tbl_extend("force", opts, { desc = "关闭浏览页" }))
end

local function render_markdown_buffer(entry, stdout, reuse_buf, state)
  local lines = vim.split((stdout or ""):gsub("\r", ""), "\n")
  while #lines > 1 and lines[#lines] == "" do
    table.remove(lines)
  end

  local buf = reuse_buf
  local is_new = not (buf and vim.api.nvim_buf_is_valid(buf))
  if is_new then
    buf = vim.api.nvim_create_buf(true, true)
    vim.bo[buf].buftype = "nofile"
    vim.bo[buf].bufhidden = "wipe"
    vim.bo[buf].swapfile = false
    set_preview_keymaps(buf)
  end

  local mode_tag = entry.raw and " [raw]" or ""
  local base_name = "html-md://" .. sanitize_title(entry.title) .. mode_tag
  local ok_name = pcall(vim.api.nvim_buf_set_name, buf, base_name)
  if not ok_name then
    pcall(vim.api.nvim_buf_set_name, buf, base_name .. " [" .. tostring(buf) .. "]")
  end

  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].filetype = "markdown"
  vim.bo[buf].modifiable = false
  vim.b[buf].htmlview_state = state

  local win = vim.api.nvim_get_current_win()
  if is_new then
    if vim.api.nvim_win_get_config(win).relative ~= "" then
      vim.cmd("split")
    else
      vim.cmd("vsplit")
    end
    win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(win, buf)
    local width = vim.api.nvim_win_get_width(win)
    if width > 120 then
      vim.api.nvim_win_set_width(win, math.floor(width / 2))
    end
    vim.wo[win].wrap = true
    vim.wo[win].linebreak = true
    vim.wo[win].spell = false
    vim.wo[win].number = false
    vim.wo[win].relativenumber = false
  else
    pcall(vim.api.nvim_win_set_cursor, win, { 1, 0 })
  end

  update_winbar(win, entry, state)
end

local function push_state(reuse_buf, entry, push_history)
  if reuse_buf and vim.api.nvim_buf_is_valid(reuse_buf) then
    local existing = current_state(reuse_buf)
    if existing and push_history ~= false then
      local hist = {}
      for i = 1, existing.index do
        hist[i] = existing.history[i]
      end
      table.insert(hist, entry)
      return { history = hist, index = #hist }
    elseif existing then
      return existing
    end
  end
  return { history = { entry }, index = 1 }
end

local function format_search_results_md(query, used_engine, items)
  local out = {
    "# Search: " .. query,
    "",
    string.format(
      "> Engine: `%s` · Results: `%d` · `f` 字母跳转 · `<CR>` 打开 · `o` 新地址/搜索 · `H`/`L` 后退/前进",
      used_engine,
      #items
    ),
    "",
  }
  for i, item in ipairs(items) do
    local title = tostring(item.title or item.url):gsub("%[", "("):gsub("%]", ")")
    local url = tostring(item.url or "")
    local host = extract_host(url)
    table.insert(out, string.format("%d. **[%s](%s)**", i, title, url))
    local snip = vim.trim(tostring(item.snippet or ""))
    if snip ~= "" then
      table.insert(out, string.format("   `%s` — %s", host, snip))
    elseif host ~= "" then
      table.insert(out, string.format("   `%s`", host))
    end
    table.insert(out, "")
  end
  return table.concat(out, "\n") .. "\n"
end

local function looks_like_login_wall(text)
  local trimmed = vim.trim(tostring(text or ""))
  if #trimmed == 0 or #trimmed > 1500 then
    return false
  end
  local lower = trimmed:lower()
  return lower:find("sign in", 1, true) ~= nil
    or lower:find("log in", 1, true) ~= nil
    or lower:find("login", 1, true) ~= nil
    or trimmed:find("登录", 1, true) ~= nil
end

local function load_entry(entry, reuse_buf, state, opts)
  opts = opts or {}
  if entry.kind == "bookmarks" then
    render_markdown_buffer(entry, bookmarks.render_markdown(), reuse_buf, state)
    return
  end

  if entry.kind == "search" then
    if entry.cached_markdown and not opts.force_refresh then
      render_markdown_buffer(entry, entry.cached_markdown, reuse_buf, state)
      return
    end
    if config.is_offline() then
      vim.notify("htmlview: 当前为离线模式，无法搜索网页", vim.log.levels.WARN)
      return
    end
    local script = M._script_path()
    if vim.fn.filereadable(script) ~= 1 then
      vim.notify("htmlview: 缺少转换脚本 " .. script, vim.log.levels.ERROR)
      return
    end
    vim.notify('htmlview: 正在搜索 "' .. entry.query .. '" ...', vim.log.levels.INFO)
    vim.system(
      { M._python_exe(), script, "--search", "--engine", entry.engine, "--limit", tostring(entry.limit), entry.query },
      { text = true },
      function(res)
        vim.schedule(function()
          if res.code ~= 0 then
            vim.notify("htmlview: 搜索失败: " .. vim.trim(tostring(res.stderr or res.code)), vim.log.levels.ERROR)
            return
          end
          local ok, items = pcall(vim.json.decode, res.stdout or "")
          if not ok or type(items) ~= "table" or #items == 0 then
            vim.notify("htmlview: 未找到相关结果（可能被搜索引擎限流或网络不可达）", vim.log.levels.WARN)
            return
          end
          local used_engine = items[1].engine or entry.engine
          local md = format_search_results_md(entry.query, used_engine, items)
          entry.cached_markdown = md
          render_markdown_buffer(entry, md, reuse_buf, state)
        end)
      end
    )
    return
  end

  local py = M._python_exe()
  local script = M._script_path()
  if vim.fn.filereadable(script) ~= 1 then
    vim.notify("htmlview: 缺少转换脚本 " .. script, vim.log.levels.ERROR)
    return
  end

  local cfg = config.get()
  local argv = { py, script }
  if cfg.backend and cfg.backend ~= "auto" then
    table.insert(argv, "--backend")
    table.insert(argv, cfg.backend)
  end
  if entry.raw then
    table.insert(argv, "--raw")
  end

  local sys_opts = { text = true }
  if entry.stdin_data ~= nil then
    table.insert(argv, "-")
    sys_opts.stdin = entry.stdin_data
  elseif is_url(entry.target) then
    if config.is_offline() then
      vim.notify("htmlview: 当前为离线模式，无法抓取网页: " .. entry.target, vim.log.levels.WARN)
      return
    end
    local cookie_file = cookies.find_for_url(entry.target)
    if cookie_file then
      table.insert(argv, "--cookie-file")
      table.insert(argv, cookie_file)
    end
    table.insert(argv, entry.target)
    vim.notify("htmlview: 正在抓取并转换 " .. entry.target .. " ...", vim.log.levels.INFO)
  else
    local expanded = vim.fs.normalize(vim.fn.expand(entry.target))
    if vim.fn.filereadable(expanded) ~= 1 then
      vim.notify("htmlview: 文件不存在: " .. expanded, vim.log.levels.ERROR)
      return
    end
    table.insert(argv, expanded)
  end

  vim.system(argv, sys_opts, function(res)
    vim.schedule(function()
      if res.code ~= 0 then
        vim.notify("htmlview: 转换失败: " .. vim.trim(tostring(res.stderr or res.code)), vim.log.levels.ERROR)
        return
      end
      if not res.stdout or vim.trim(res.stdout) == "" then
        vim.notify("htmlview: 未提取到可显示的正文内容（可按 R 或用 :HtmlToMd! 保留完整 body）", vim.log.levels.WARN)
        return
      end
      render_markdown_buffer(entry, res.stdout, reuse_buf, state)
      if is_url(entry.target) and looks_like_login_wall(res.stdout) then
        local host = extract_host(entry.target)
        vim.notify(
          "htmlview: 疑似需要登录；可按 gx 在浏览器登录，然后用 :HtmlCookieSet " .. host .. " 保存会话 Cookie",
          vim.log.levels.INFO
        )
      end
    end)
  end)
end

---@param target? string  HTML file path, URL, or nil/"" to convert current buffer
---@param opts? { raw?: boolean, reuse_buf?: integer, push_history?: boolean }
local function use_gui(opts)
  opts = opts or {}
  if opts.text == true or opts.raw == true then
    return false
  end
  local cfg = config.get()
  if cfg.browser and cfg.browser.default == false then
    return false
  end
  return require("htmlview.browser").available()
end

function M.open(target, opts)
  opts = opts or {}
  local raw = opts.raw == true
  target = vim.trim(tostring(target or ""))

  if target ~= "" and use_gui(opts) then
    if is_url(target) then
      if config.is_offline() then
        vim.notify("htmlview: 当前为离线模式，无法打开网页", vim.log.levels.WARN)
        return
      end
      return require("htmlview.browser").open(target)
    end
    local expanded = vim.fs.normalize(vim.fn.expand(target))
    if vim.fn.filereadable(expanded) == 1 then
      return require("htmlview.browser").open(expanded)
    end
  end

  local entry = { kind = "page", raw = raw }
  if target == "" then
    local buf = vim.api.nvim_get_current_buf()
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local content = table.concat(lines, "\n")
    if vim.trim(content) == "" then
      M.omnibox({ new_split = false })
      return
    end
    local name = vim.api.nvim_buf_get_name(buf)
    entry.stdin_data = content
    entry.target = name ~= "" and vim.fs.normalize(name) or ""
    entry.title = name ~= "" and vim.fn.fnamemodify(name, ":t") or "buffer"
  elseif is_url(target) then
    entry.target = target
    entry.title = target
  else
    local expanded = vim.fs.normalize(vim.fn.expand(target))
    entry.target = expanded
    entry.title = vim.fn.fnamemodify(expanded, ":t")
  end

  local reuse_buf = opts.reuse_buf
  local state = push_state(reuse_buf, entry, opts.push_history)
  load_entry(entry, reuse_buf, state)
end

local function navigate_link(found, new_split)
  local buf = vim.api.nvim_get_current_buf()
  local entry = current_entry(buf)
  local base = entry and entry.target or vim.api.nvim_buf_get_name(buf)
  local resolved = M._resolve_target(found.target, base)
  if found.is_image then
    M.open_image(resolved)
    return
  end
  local reuse = (not new_split and current_state(buf)) and buf or nil
  M.open(resolved, {
    raw = entry and entry.raw or false,
    reuse_buf = reuse,
    push_history = true,
  })
end

---Activate Vimium-style link hints (`f` / `F`).
---@param opts? { new_split?: boolean }
function M.hints(opts)
  opts = opts or {}
  hints.pick(M._extract_all_links, function(picked)
    navigate_link(picked, opts.new_split == true)
  end)
end

---Follow the Markdown link or bare URL under cursor in a preview buffer.
---@param opts? { new_split?: boolean }
function M.follow_link(opts)
  opts = opts or {}
  local line = vim.api.nvim_get_current_line()
  local col = vim.api.nvim_win_get_cursor(0)[2] + 1
  local found = M._extract_link_at(line, col)
  if not found then
    vim.notify("htmlview: 当前行未找到链接或图片", vim.log.levels.INFO)
    return
  end
  navigate_link(found, opts.new_split == true)
end

function M.back()
  local buf = vim.api.nvim_get_current_buf()
  local state = current_state(buf)
  if not state or state.index <= 1 then
    vim.notify("htmlview: 已是第一页", vim.log.levels.INFO)
    return
  end
  local next_state = { history = state.history, index = state.index - 1 }
  load_entry(next_state.history[next_state.index], buf, next_state)
end

function M.forward()
  local buf = vim.api.nvim_get_current_buf()
  local state = current_state(buf)
  if not state or state.index >= #state.history then
    vim.notify("htmlview: 已是最新页", vim.log.levels.INFO)
    return
  end
  local next_state = { history = state.history, index = state.index + 1 }
  load_entry(next_state.history[next_state.index], buf, next_state)
end

function M.reload()
  local buf = vim.api.nvim_get_current_buf()
  local state = current_state(buf)
  local entry = current_entry(buf)
  if not state or not entry then
    return
  end
  load_entry(entry, buf, state, { force_refresh = true })
end

function M.toggle_raw()
  local buf = vim.api.nvim_get_current_buf()
  local state = current_state(buf)
  local entry = current_entry(buf)
  if not state or not entry then
    return
  end
  if entry.kind ~= "page" then
    vim.notify("htmlview: 当前页面不支持切换 raw 模式", vim.log.levels.INFO)
    return
  end
  entry.raw = not entry.raw
  load_entry(entry, buf, state, { force_refresh = true })
end

function M.yank_url()
  local buf = vim.api.nvim_get_current_buf()
  local entry = current_entry(buf)
  local url = entry and entry.target or ""
  if url == "" then
    vim.notify("htmlview: 当前页没有可复制的 URL", vim.log.levels.WARN)
    return
  end
  pcall(vim.fn.setreg, "+", url)
  pcall(vim.fn.setreg, '"', url)
  vim.notify("htmlview: 已复制 " .. url, vim.log.levels.INFO)
end

function M.toggle_bookmark()
  local buf = vim.api.nvim_get_current_buf()
  local state = current_state(buf)
  local entry = current_entry(buf)
  local url = entry and entry.target or ""
  if url == "" then
    vim.notify("htmlview: 当前页无法加入书签", vim.log.levels.WARN)
    return
  end
  local added = bookmarks.toggle(url, entry.title)
  update_winbar(vim.api.nvim_get_current_win(), entry, state)
  vim.notify(added and ("htmlview: 已收藏 " .. url) or ("htmlview: 已取消收藏 " .. url), vim.log.levels.INFO)
end

function M.open_bookmarks(opts)
  opts = opts or {}
  local cur_buf = vim.api.nvim_get_current_buf()
  local reuse_buf = (not opts.new_split and current_state(cur_buf)) and cur_buf or nil
  local entry = { kind = "bookmarks", title = "Bookmarks", target = "" }
  local state = push_state(reuse_buf, entry, true)
  load_entry(entry, reuse_buf, state)
end

local function collect_buffer_images(buf)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local images = {}
  local seen = {}
  for row, line in ipairs(lines) do
    for _, m in ipairs(M._extract_all_links(line)) do
      if m.is_image and not seen[m.target] then
        seen[m.target] = true
        table.insert(images, { row = row, target = m.target })
      end
    end
  end
  return images
end

M._collect_buffer_images = collect_buffer_images

---Open a local or remote image with the system image viewer.
---@param target? string
function M.open_image(target)
  local buf = vim.api.nvim_get_current_buf()
  local entry = current_entry(buf)
  local base = entry and entry.target or vim.api.nvim_buf_get_name(buf)

  target = vim.trim(tostring(target or ""))
  if target == "" then
    local line = vim.api.nvim_get_current_line()
    local col = vim.api.nvim_win_get_cursor(0)[2] + 1
    local found = M._extract_link_at(line, col)
    if found and found.is_image then
      target = found.target
    else
      local images = collect_buffer_images(buf)
      if #images == 1 then
        target = images[1].target
      elseif #images > 1 then
        vim.ui.select(images, {
          prompt = string.format("选择当前页图片（共 %d 张）:", #images),
          format_item = function(item)
            return string.format("L%-4d %s", item.row, item.target)
          end,
        }, function(choice)
          if choice and choice.target then
            M.open_image(choice.target)
          end
        end)
        return
      elseif found then
        target = found.target
      else
        vim.ui.input({ prompt = "图片路径或 URL: " }, function(input)
          if input and vim.trim(input) ~= "" then
            M.open_image(input)
          end
        end)
        return
      end
    end
  end

  local resolved = M._resolve_target(target, base)
  if is_url(resolved) then
    local script = M._script_path()
    local img_argv = { M._python_exe(), script, "--fetch-image" }
    local cookie_file = cookies.find_for_url(resolved)
    if cookie_file then
      table.insert(img_argv, "--cookie-file")
      table.insert(img_argv, cookie_file)
    end
    table.insert(img_argv, resolved)
    local env = config.is_offline() and { NVIM_OFFLINE = "1" } or nil
    vim.system(img_argv, { text = true, env = env }, function(res)
      vim.schedule(function()
        if res.code ~= 0 or not res.stdout or vim.trim(res.stdout) == "" then
          vim.notify("htmlview: 图片下载失败: " .. vim.trim(tostring(res.stderr or res.code)), vim.log.levels.ERROR)
          return
        end
        open_external(vim.trim(res.stdout))
      end)
    end)
    return
  end

  local local_path = vim.fs.normalize(vim.fn.expand(resolved))
  if vim.fn.filereadable(local_path) ~= 1 then
    vim.notify("htmlview: 图片文件不存在: " .. local_path, vim.log.levels.ERROR)
    return
  end
  open_external(local_path)
end

local function get_visual_selection()
  local mode = vim.fn.mode()
  if mode ~= "v" and mode ~= "V" and mode ~= "\22" then
    return ""
  end
  local s_pos = vim.fn.getpos("v")
  local e_pos = vim.fn.getpos(".")
  local lines = vim.fn.getregion(s_pos, e_pos, { type = mode })
  return vim.trim(table.concat(lines, " "):gsub("%s+", " "))
end

---@param query? string
---@param opts? { engine?: string, limit?: integer, new_split?: boolean }
function M.search(query, opts)
  opts = opts or {}
  if config.is_offline() then
    vim.notify("htmlview: 当前为离线模式，无法搜索网页", vim.log.levels.WARN)
    return
  end

  query = vim.trim(tostring(query or ""))
  if query == "" then
    local sel = get_visual_selection()
    if sel ~= "" then
      query = sel
    else
      vim.ui.input({ prompt = "Web 搜索（Google -> Bing）: " }, function(input)
        if input and vim.trim(input) ~= "" then
          M.search(input, opts)
        end
      end)
      return
    end
  end

  local cfg = config.get()
  local engine = opts.engine or (cfg.search and cfg.search.engine) or "auto"
  local limit = opts.limit or (cfg.search and cfg.search.limit) or 10
  if use_gui(opts) then
    local browser = require("htmlview.browser")
    return browser.open(browser.search_url(query, engine))
  end
  local cur_buf = vim.api.nvim_get_current_buf()
  local reuse_buf = (not opts.new_split and current_state(cur_buf)) and cur_buf or nil

  local entry = {
    kind = "search",
    query = query,
    engine = engine,
    limit = limit,
    title = "Search: " .. query,
    target = "",
  }
  local state = push_state(reuse_buf, entry, true)
  load_entry(entry, reuse_buf, state)
end

---Vimium-style Omnibox (`o` / `O`): accepts URL, domain, local HTML file, or search query.
---@param opts? { new_split?: boolean }
function M.omnibox(opts)
  opts = opts or {}
  local cur_buf = vim.api.nvim_get_current_buf()
  local entry = current_entry(cur_buf)
  local default_text = (entry and entry.target and entry.target ~= "") and entry.target or ""
  local prompt_str = opts.new_split and "Open (new split) URL / 文件 / 搜索词: " or "Open URL / 文件 / 搜索词: "
  vim.ui.input({ prompt = prompt_str, default = default_text }, function(input)
    if not input or vim.trim(input) == "" then
      return
    end
    local parsed = M._classify_omnibox(input)
    local reuse_buf = (not opts.new_split and current_state(cur_buf)) and cur_buf or nil
    if parsed.kind == "search" then
      M.search(parsed.value, { new_split = opts.new_split })
    else
      M.open(parsed.value, { reuse_buf = reuse_buf, push_history = true })
    end
  end)
end

function M.cookie_set(domain_arg)
  local buf = vim.api.nvim_get_current_buf()
  local entry = current_entry(buf)
  local default_domain = cookies.normalize_domain(domain_arg or (entry and entry.target) or "")

  local function ask_value(domain)
    vim.ui.input({
      prompt = string.format("粘贴 %s 的 Cookie 头或 cookies.txt 路径: ", domain),
    }, function(raw)
      if not raw or vim.trim(raw) == "" then
        return
      end
      local ok, info = cookies.set(domain, raw)
      if ok then
        vim.notify("htmlview: 已保存 " .. domain .. " 的本地 Cookie -> " .. info, vim.log.levels.INFO)
      else
        vim.notify("htmlview: 保存 Cookie 失败: " .. tostring(info), vim.log.levels.ERROR)
      end
    end)
  end

  if default_domain ~= "" then
    ask_value(default_domain)
  else
    vim.ui.input({ prompt = "目标域名（例如 github.com）: " }, function(d)
      local norm = cookies.normalize_domain(d or "")
      if norm ~= "" then
        ask_value(norm)
      end
    end)
  end
end

function M.cookie_list()
  local domains = cookies.list()
  if #domains == 0 then
    vim.notify("htmlview: 当前没有保存任何站点的本地 Cookie", vim.log.levels.INFO)
    return
  end
  vim.notify("htmlview: 已保存 Cookie 的域名: " .. table.concat(domains, ", "), vim.log.levels.INFO)
end

function M.cookie_clear(domain_arg)
  local n = cookies.clear(domain_arg)
  if domain_arg and vim.trim(domain_arg) ~= "" then
    vim.notify(
      n > 0 and ("htmlview: 已清除 " .. domain_arg .. " 的 Cookie") or ("htmlview: 未找到 " .. domain_arg .. " 的 Cookie"),
      vim.log.levels.INFO
    )
  else
    vim.notify(string.format("htmlview: 已清除全部本地 Cookie（共 %d 个域名）", n), vim.log.levels.INFO)
  end
end

---@param opts? { raw?: boolean }
function M.prompt(opts)
  M.omnibox(opts)
end

function M.setup(opts)
  local cfg = config.setup(opts)
  if type(cfg.keymaps) == "table" then
    if cfg.keymaps.preview_buffer and cfg.keymaps.preview_buffer ~= "" then
      vim.keymap.set("n", cfg.keymaps.preview_buffer, function()
        M.open()
      end, { desc = "HTML 转 Markdown 预览（当前缓冲区）" })
    end
    if cfg.keymaps.prompt and cfg.keymaps.prompt ~= "" then
      vim.keymap.set("n", cfg.keymaps.prompt, function()
        M.omnibox()
      end, { desc = "网页/HTML 转 Markdown 浏览 (Omnibox)" })
    end
    if cfg.keymaps.image and cfg.keymaps.image ~= "" then
      vim.keymap.set("n", cfg.keymaps.image, function()
        M.open_image()
      end, { desc = "查看光标下图片（本地/网络）" })
    end
    if cfg.keymaps.search and cfg.keymaps.search ~= "" then
      vim.keymap.set({ "n", "v" }, cfg.keymaps.search, function()
        M.search()
      end, { desc = "Web 搜索（Google -> Bing）" })
    end
  end
  return cfg
end

return M
