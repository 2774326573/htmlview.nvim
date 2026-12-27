-- A local WebView2 control lives in the WezTerm client area, over a scratch split.
local M = {}
local api = vim.api
local config = require("htmlview.config")
local bilingual = require("htmlview.bilingual")
local session
local warm
local leave_autocmd_added = false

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

local function close(s, hard)
  if s ~= session then return end
  if s.cancel_save then s.cancel_save() end
  bilingual.cancel(s)
  session = nil
  if s.watch_timer then
    pcall(s.watch_timer.stop, s.watch_timer)
    pcall(s.watch_timer.close, s.watch_timer)
    s.watch_timer = nil
  end
  api.nvim_del_augroup_by_id(s.group)
  if hard or not s.job or s.job <= 0 then
    send(s, "quit")
    warm = nil
  else
    -- Keep WebView2 warm in the background so reopening is near-instant.
    local cur_state = api.nvim_buf_is_valid(s.buf) and (vim.b[s.buf].htmlview_browser or {}) or {}
    send(s, "layout", nil, { X = 0, Y = 0, W = 1, H = 1, Show = false })
    warm = {
      job = s.job,
      request = s.request,
      last_url = cur_state.url or s.url,
      last_state = cur_state,
      pane = s.pane,
      marker = s.marker,
    }
  end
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

local function float_overlaps_browser(w, win)
  local float = api.nvim_win_get_config(w)
  if float.relative == "" or float.hide then
    return false
  end
  local buf = api.nvim_win_get_buf(w)
  local ft = vim.bo[buf].filetype
  if ft == "snacks_notif" or ft == "notify" or ft == "noice_mini" then
    return false
  end
  local pos = api.nvim_win_get_position(w) -- 0-based { row, col }
  local has_border = float.border ~= nil and float.border ~= "" and float.border ~= "none"
  local bw = has_border and 2 or 0
  local bh = has_border and 2 or 0
  local f_left = pos[2] + 1
  local f_top = pos[1] + 1
  local f_right = f_left + (float.width or 0) + bw - 1
  local f_bottom = f_top + (float.height or 0) + bh - 1
  local b_left = win.wincol
  local b_top = win.winrow
  local b_right = win.wincol + win.width - 1
  local b_bottom = win.winrow + win.height + (win.winbar or 0) - 1
  return f_left <= b_right and f_right >= b_left and f_top <= b_bottom and f_bottom >= b_top
end

local function position(s)
  local win = vim.fn.getwininfo(s.win)[1]
  if not win then return end
  local p = s.pane
  local cw, ch = p.size.pixel_width / p.size.cols, p.size.pixel_height / p.size.rows
  local pad = config.get().browser or {}
  local visible = api.nvim_win_get_tabpage(s.win) == api.nvim_get_current_tabpage()
    and win.width >= 32 and win.height >= 5
  if visible then
    for _, w in ipairs(api.nvim_tabpage_list_wins(0)) do
      if float_overlaps_browser(w, win) then
        visible = false
        break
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
        local cur_s = session
        if ok and event.transfer then
          require("htmlview.downloads").update(event.transfer, cur_s ~= nil)
          event.transfer = nil
        end
        if ok and event.showDownloads and cur_s then
          vim.schedule(function() require("htmlview.downloads").open() end)
        end
        if ok and cur_s then
          if event.saveId then
            vim.schedule(function()
              local function reply(path)
                send(cur_s, "saveReply", nil, nil, { id = event.saveId, path = path })
              end
              if not active(cur_s) then return reply() end
              require("htmlview.save").open(cur_s, event.savePath, reply)
            end)
          end
          bilingual.event(cur_s, event, function(action, value)
            send(cur_s, action, nil, nil, value)
          end)
          event.paragraph, event.translateSelection = nil, nil
          if event.titleLost then set_title(cur_s) end
          if event.warning or event.error then warn(event.warning or event.error) end
          if event.close or event.error then close(cur_s, true); return end
          if event.loaded == false and event.status ~= "OperationCanceled" then warn(event.status) end
          if active(cur_s) then
            local state = vim.b[cur_s.buf].htmlview_browser or {}
            vim.b[cur_s.buf].htmlview_browser = vim.tbl_extend("force", state, event)
            if event.url or event.title or event.chromeTitle then
              local cur = vim.b[cur_s.buf].htmlview_browser
              require("htmlview.history").record(cur.url, cur.title or cur.chromeTitle)
            end
            cur_s.update(event)
          end
        end
      end
    end,
    on_exit = function(_, code)
      warm = nil
      if session then
        close(session, true)
        if code ~= 0 then warn("WebView2 stopped (exit " .. code .. ")") end
      end
    end,
  })
  if s.job <= 0 then close(s, true); warn("Unable to start HtmlView.Browser.exe") end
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
  return require("htmlview")._plugin_root() .. "/browser/bin/Release/nvim-ui/HtmlView.Browser.exe"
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

function M.home_url()
  local b = config.get().browser or {}
  if type(b.home) == "string" and vim.trim(b.home) ~= "" then
    return vim.trim(b.home)
  end
  return "htmlview://home"
end

function M.toggle()
  if session then
    close(session)
  else
    M.open()
  end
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
  if vim.fn.executable(exe) == 0 then return warn("Build the helper with dotnet build browser -c Release -o browser/bin/Release/nvim-ui") end
  local raw_url = vim.trim(url or "")
  url = raw_url
  if url == "" then
    url = M.home_url()
  end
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
  if not leave_autocmd_added then
    leave_autocmd_added = true
    api.nvim_create_autocmd("VimLeavePre", {
      callback = function()
        if session then
          close(session, true)
        elseif warm and warm.job and warm.job > 0 then
          send(warm, "quit")
          warm = nil
        end
      end,
    })
  end
  local reusing = warm and warm.job and warm.job > 0
  local w = warm
  warm = nil
  local s = {
    buf = buf, win = win, pid = pid, url = url, exe = exe, chrome = profile,
    job = reusing and w.job or nil,
    request = reusing and w.request or 0,
    pane = reusing and w.pane or nil,
    bounds = reusing and { X = 0, Y = 0, W = 1, H = 1, Show = false } or nil,
    marker = "HTMLView Vim [" .. vim.fn.getpid() .. "]",
    old_title = vim.o.titlestring, title_enabled = vim.o.title,
    group = api.nvim_create_augroup("HtmlViewBrowser", { clear = true }),
  }
  session = s
  if reusing and w.last_state then
    vim.b[buf].htmlview_browser = w.last_state
  end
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
  api.nvim_create_autocmd({ "WinResized", "WinEnter", "WinNew", "WinClosed", "BufWinEnter", "BufWinLeave", "ModeChanged", "TabEnter", "TabClosed", "VimResized", "FocusGained" }, {
    group = s.group,
    callback = function(ev)
      vim.schedule(function()
        if not active(s) or not s.pane then return end
        if ev.event == "VimResized" or ev.event == "FocusGained" or ev.event == "TabEnter" then measure(s) else position(s) end
      end)
    end,
  })
  -- Catch floating windows toggled via nvim_win_hide / nvim_win_set_config(hide=...)
  local timer = vim.uv.new_timer()
  if timer then
    s.watch_timer = timer
    timer:start(150, 150, vim.schedule_wrap(function()
      if active(s) and s.pane then position(s) end
    end))
  end
  if reusing then
    set_title(s)
    -- Show immediately using cached pane geometry while re-measuring in background.
    if s.pane then position(s) end
    if raw_url ~= "" and raw_url ~= w.last_url then
      send(s, "open", url)
    end
    measure(s)
  else
    -- Start the helper in parallel with pane measurement to shave cold-start latency.
    set_title(s)
    start(s)
    measure(s)
  end
end

return M
