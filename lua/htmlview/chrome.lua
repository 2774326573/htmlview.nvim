-- Chrome owns its sessions. HTMLView only needs profile names and bookmark trees.
local M = {}
local config = require("htmlview.config")
local selected
local function warn(msg) vim.notify("HTMLView · " .. msg, vim.log.levels.WARN) end

local function read_json(path)
  local ok, obj = pcall(function()
    return vim.json.decode(table.concat(vim.fn.readfile(path, "b"), "\n"))
  end)
  if ok and type(obj) == "table" then return obj end
end

local function root()
  return vim.fs.joinpath(vim.env.LOCALAPPDATA or "", "Google", "Chrome", "User Data")
end

local function executable()
  local name = "Google/Chrome/Application/chrome.exe"
  for _, env in ipairs({ "ProgramFiles", "ProgramFiles(x86)", "LOCALAPPDATA" }) do
    local path = vim.env[env] and vim.fs.joinpath(vim.env[env], name)
    if path and vim.fn.executable(path) == 1 then return path end
  end
end

-- Only choose directories Chrome already knows. Never create a fresh profile by accident.
function M.profiles()
  local state = read_json(root() .. "/Local State")
  local profile = state and state.profile or {}
  local all = {}
  for dir, info in pairs(profile.info_cache or {}) do
    if (dir == "Default" or dir:match("^Profile %d+$")) and vim.fn.isdirectory(root() .. "/" .. dir) == 1 then
      all[#all + 1] = { dir = dir, label = dir .. " · " .. (info.name or "") }
    end
  end
  local current = selected or profile.last_used
  table.sort(all, function(a, b)
    if a.dir == current then return b.dir ~= current end
    if b.dir == current then return false end
    return a.dir < b.dir
  end)
  return all, current
end

function M.setup_info(copy)
  local base = vim.fs.joinpath(require("htmlview")._plugin_root(), "browser")
  local folder = vim.fs.joinpath(base, "extension")
  if vim.fn.has("win32") == 1 then folder = folder:gsub("/", "\\") end
  if copy then vim.fn.setreg("+", folder) end
  vim.notify(table.concat({
    "HTMLView · Chrome 扩展",
    "首次安装请在插件目录编译并运行 browser/install-host.ps1。",
    "在所选 Chrome 配置中打开 chrome://extensions，开启开发者模式，加载已解压的扩展程序。",
    folder,
    copy and "已复制扩展目录。" or "运行 :ChromeSetup! 可复制目录。",
    "重新打开 :Chrome https://example.org，窗口栏显示 CHROME+ 即已连接。",
  }, "\n"))
end

function M.select_profile()
  local profiles, current = M.profiles()
  if #profiles == 0 then return warn("没有找到本机 Chrome 配置") end
  local choices = { { label = "自动 · 跟随 Chrome 最近使用的配置" } }
  vim.list_extend(choices, profiles)
  vim.ui.select(choices, {
    prompt = "当前 Chrome 配置 · " .. (current or "自动"),
    format_item = function(item) return item.label end,
  }, function(choice)
    if choice then
      selected = choice.dir
      vim.notify("HTMLView · " .. choice.label)
    end
  end)
end

local function web_url(raw)
  local url = vim.trim(raw or "")
  if url == "" or url:find("[%c%s]") then return end
  if not url:match("^[%a][%w+.-]*:") then url = "https://" .. url end
  local host = url:lower():match("^https?://([^/?#]+)")
  if not host or host:find("[@\\]") then return end
  host = host:gsub(":%d+$", ""):gsub("%.$", "")
  return url, host
end

function M.routes(raw)
  local _, host = web_url(raw)
  if not host then return false end
  for _, domain in ipairs((config.get().chrome or {}).domains or {}) do
    if host == domain or vim.endswith(host, "." .. domain) then return true end
  end
  return false
end

function M.open(raw, profile, external)
  if config.is_offline() then return warn("离线模式下不能用 Chrome 打开网页") end
  local url = web_url(raw)
  if not url then return warn("请输入 HTTP 或 HTTPS 网址") end
  local exe = executable()
  if not exe then return warn("未找到 Google Chrome") end
  local profiles, current = M.profiles()
  local dir = profile or current
  if not vim.iter(profiles):any(function(item) return item.dir == dir end) then
    return warn("请选择有效的 Chrome 配置 · :ChromeProfile")
  end
  if not external then
    return require("htmlview.browser").open(url, false, dir)
  end
  -- argv form avoids a shell interpreting URL parameters as commands.
  local id = vim.fn.jobstart({ exe, "--profile-directory=" .. dir, url }, {
    detach = true, stdin = "null",
    on_exit = function(_, code)
      if code ~= 0 then warn("Chrome 启动失败，退出码 " .. code) end
    end,
  })
  if id <= 0 then return warn("无法启动 Chrome") end
  return id
end

function M.current(raw, external)
  if raw and raw ~= "" then return M.open(raw, nil, external) end
  local url = (vim.b.htmlview_browser or {}).url
  if url and url:match("^https?://") then return M.open(url, nil, external) end
  vim.ui.input({ prompt = "在 Chrome 打开网址  " }, function(value)
    if value and value ~= "" then M.open(value, nil, external) end
  end)
end

function M.bookmarks()
  local items, seen = {}, {}
  for _, profile in ipairs(M.profiles()) do
    local function walk(node, path)
      if type(node) ~= "table" then return end
      local name = (node.name or ""):gsub("%c", " ")
      if node.type == "url" then
        local url = node.url
        if type(url) ~= "string" or not url:match("^https?://") or not web_url(url) then return end
        local key = profile.dir .. "\n" .. path .. "\n" .. url
        if seen[key] then return end
        seen[key] = true
        items[#items + 1] = { profile = profile.dir, path = path, url = url, name = name ~= "" and name or url }
      else
        local folder = path == "" and name or (path .. " / " .. name)
        for _, child in ipairs(node.children or {}) do walk(child, folder) end
      end
    end
    for _, file in ipairs({ "Bookmarks", "AccountBookmarks" }) do
      local path = vim.fs.joinpath(root(), profile.dir, file)
      if vim.fn.filereadable(path) == 1 then
        local data = read_json(path)
        if not data then warn(profile.dir .. " 书签读取失败，请稍后重试") end
        local roots = data and data.roots or {}
        for _, key in ipairs({ "bookmark_bar", "other", "synced" }) do walk(roots[key], "") end
      end
    end
  end
  return items
end

function M.pick(force_chrome)
  local items = M.bookmarks()
  if #items == 0 then return warn("未找到 Chrome 网页书签") end
  vim.ui.select(items, {
    prompt = ("Chrome 书签 · %d"):format(#items),
    format_item = function(item)
      return ("[%s] %s  ·  %s  ·  %s"):format(item.profile, item.name, item.path, item.url:match("^https?://([^/?#]+)"))
    end,
  }, function(item)
    if not item then return end
    vim.schedule(function()
      if force_chrome or M.routes(item.url) then
        M.open(item.url, item.profile)
      else
        require("htmlview.browser").open(item.url)
      end
    end)
  end)
end

return M
