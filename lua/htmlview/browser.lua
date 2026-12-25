-- A local WebView2 control lives in the WezTerm client area, over a scratch split.
local M = {}
local api = vim.api
local config = require("htmlview.config")
local session

local function warn(message)
  vim.notify("HTMLView: " .. message, vim.log.levels.WARN)
end

local function send(s, action, url, bounds, value)
  if s.job and s.job > 0 then
    s.request = (s.request or 0) + 1
    local payload = vim.json.encode({
      Action = action, Url = url, Bounds = bounds, Value = value, Request = s.request,
      ChromeProfile = (action == "open" or action == "init") and s.chrome or nil,
    })
    pcall(vim.fn.chansend, s.job, payload .. "\n")
    return s.request
  end
end

local function close(s)
  if s ~= session then return end
  session = nil
  api.nvim_del_augroup_by_id(s.group)
  send(s, "quit")
  if vim.o.titlestring == s.marker then
    vim.o.titlestring = s.old_title
    vim.o.title = s.title_enabled
  end
  vim.schedule(function()
    if api.nvim_win_is_valid(s.win) and api.nvim_win_get_buf(s.win) == s.buf then
      pcall(function() vim.wo[s.win].winbar = "" end)
      local tab = api.nvim_win_get_tabpage(s.win)
      if #api.nvim_tabpage_list_wins(tab) > 1 then
        pcall(api.nvim_win_close, s.win, true)
      end
    end
    if api.nvim_buf_is_valid(s.buf) then
      pcall(api.nvim_buf_delete, s.buf, { force = true })
    end
  end)
end

local function active(s)
  return s == session and api.nvim_win_is_valid(s.win) and api.nvim_win_get_buf(s.win) == s.buf
end

local function position(s)
  local win = vim.fn.getwininfo(s.win)[1]
  local p = s.pane
  local cw, ch = p.size.pixel_width / p.size.cols, p.size.pixel_height / p.size.rows
  local pad = config.get().browser or {}
  local visible = api.nvim_win_get_tabpage(s.win) == api.nvim_get_current_tabpage()
    and win.width >= 32 and win.height >= 5
  if visible then
    for _, w in ipairs(api.nvim_tabpage_list_wins(0)) do
      local float = api.nvim_win_get_config(w)
      if float.relative ~= "" and float.focusable and not float.hide
        and (w == api.nvim_get_current_win() or vim.fn.mode() == "c") then
        local pos = api.nvim_win_get_position(w)
        if pos[2] + float.width >= win.wincol and pos[2] < win.wincol - 1 + win.width
          and pos[1] + float.height >= win.winrow and pos[1] < win.winrow - 1 + win.height + win.winbar then
          visible = false
          break
        end
      end
    end
  end
  local bounds = {
    X = math.floor((pad.left or 10) + (p.left_col + win.wincol - 1) * cw),
    Y = math.floor((pad.top or 8) + (p.top_row + win.winrow - 1 + win.winbar) * ch),
    W = math.floor(win.width * cw),
    H = math.floor(win.height * ch),
    Show = visible,
  }
  if not vim.deep_equal(bounds, s.bounds) then
    send(s, s.bounds and "layout" or "init", not s.bounds and s.url or nil, bounds)
    s.bounds = bounds
  end
end

local function set_title(s)
  api.nvim_ui_send("\27]2;" .. s.marker .. "\7")
end

local function start(s)
  local partial = ""
  s.job = vim.fn.jobstart({ s.exe, s.pid, s.marker }, {
    detach = true,
    on_stdout = function(_, data)
      data[1] = partial .. data[1]
      partial = table.remove(data)
      for _, line in ipairs(data) do
        local ok, event = pcall(vim.json.decode, line)
        if ok and s == session then
          if event.titleLost then set_title(s) end
          if event.warning or event.error then warn(event.warning or event.error) end
          if event.close or event.error then close(s); return end
          if event.loaded == false and event.status ~= "OperationCanceled" then warn(event.status) end
          if active(s) then
            local state = vim.b[s.buf].htmlview_browser or {}
            vim.b[s.buf].htmlview_browser = vim.tbl_extend("force", state, event)
            s.update(event)
          end
        end
      end
    end,
    on_exit = function(_, code)
      if s == session then
        close(s)
        if code ~= 0 then warn("WebView2 stopped (exit " .. code .. ")") end
      end
    end,
  })
  if s.job <= 0 then close(s); warn("Unable to start HtmlView.Browser.exe") end
end

local function measure(s)
  local cli = vim.env.WEZTERM_EXECUTABLE_DIR .. "/wezterm.exe"
  vim.system({ cli, "cli", "list", "--format", "json" }, { text = true, timeout = 3500 },
    vim.schedule_wrap(function(result)
      if not active(s) then return end
      local ok, panes = pcall(vim.json.decode, result.stdout or "")
      if ok then
        for _, p in ipairs(panes) do
          if tostring(p.pane_id) == vim.env.WEZTERM_PANE then
            s.pane = p
            -- Console jobs can replace the title without invalidating Nvim's cached title.
            if p.title ~= s.marker then set_title(s) end
            if not s.job then start(s) end
            if active(s) then position(s) end
            return
          end
        end
      end
      close(s)
      warn("Could not measure the current WezTerm pane")
    end))
end

local function url_encode(text)
  return (tostring(text or ""):gsub("([^%w%-_%.~])", function(c)
    return string.format("%%%02X", string.byte(c))
  end))
end

function M.exe_path()
  return require("htmlview")._plugin_root() .. "/browser/bin/Release/net10.0-windows/HtmlView.Browser.exe"
end

function M.available()
  local pid = (vim.env.WEZTERM_UNIX_SOCKET or ""):match("gui%-sock%-(%d+)$")
  if vim.fn.has("win32") == 0 or not pid or not vim.env.WEZTERM_EXECUTABLE_DIR or not api.nvim_ui_send then
    return false
  end
  return vim.fn.executable(M.exe_path()) == 1
end

function M.search_url(query, engine)
  local q = url_encode(vim.trim(tostring(query or "")))
  local eng = tostring(engine or (config.get().search and config.get().search.engine) or "auto"):lower()
  if eng == "google" then
    return "https://www.google.com/search?q=" .. q
  elseif eng == "ddg" then
    return "https://duckduckgo.com/?q=" .. q
  elseif eng == "wiki" then
    return "https://en.wikipedia.org/w/index.php?search=" .. q
  end
  return "https://www.bing.com/search?q=" .. q
end

function M.open(url, force_embedded, profile)
  if config.is_offline() then return warn("Browser disabled in offline mode") end
  local chrome = require("htmlview.chrome")
  if not profile and not force_embedded and chrome.routes(url) then return chrome.open(url) end
  local pid = (vim.env.WEZTERM_UNIX_SOCKET or ""):match("gui%-sock%-(%d+)$")
  if vim.fn.has("win32") == 0 or not pid or not vim.env.WEZTERM_EXECUTABLE_DIR or not api.nvim_ui_send then
    return warn("The graphical prototype requires local WezTerm on Windows. Use :HtmlToMd for text.")
  end
  local exe = M.exe_path()
  if vim.fn.executable(exe) == 0 then return warn("Build the helper with dotnet build browser -c Release") end
  url = vim.trim(url or "")
  if url ~= "" and not url:match("^%a+://") and vim.fn.filereadable(url) == 1 then
    url = vim.uri_from_fname(vim.fn.fnamemodify(url, ":p"))
  end
  if session then
    api.nvim_set_current_win(session.win)
    session.url = url
    session.chrome = profile
    set_title(session)
    send(session, "open", url)
    return
  end

  local buf = api.nvim_create_buf(false, true)
  local side = ((config.get().browser or {}).split == "left") and "left" or "right"
  local win = api.nvim_open_win(buf, true, { split = side, win = -1 })
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "htmlview-browser"
  vim.bo[buf].modifiable = false
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"
  local s = {
    buf = buf, win = win, pid = pid, url = url, exe = exe, chrome = profile,
    marker = "HTMLView Vim [" .. vim.fn.getpid() .. "]",
    old_title = vim.o.titlestring, title_enabled = vim.o.title,
    group = api.nvim_create_augroup("HtmlViewBrowser", { clear = true }),
  }
  session = s
  -- The marker identifies this one window and hides the control on other terminal tabs.
  vim.o.titlestring = s.marker
  vim.o.title = true
  vim.cmd("redraw")
  require("htmlview.browser_keys").attach(s, function(action, value)
    return send(s, action, nil, nil, value)
  end, M.open, function() close(s) end)
  api.nvim_create_autocmd({ "BufWinLeave", "BufWipeout" }, {
    group = s.group, buffer = buf, callback = function() close(s) end,
  })
  api.nvim_create_autocmd("VimLeavePre", { group = s.group, callback = function() close(s) end })
  api.nvim_create_autocmd({ "WinResized", "WinEnter", "WinNew", "WinClosed", "TabEnter", "TabClosed", "VimResized", "FocusGained" }, {
    group = s.group,
    callback = function(ev)
      vim.schedule(function()
        if not active(s) or not s.pane then return end
        if ev.event == "VimResized" or ev.event == "FocusGained" then measure(s) else position(s) end
      end)
    end,
  })
  vim.defer_fn(function() if active(s) then measure(s) end end, 180)
end

return M
