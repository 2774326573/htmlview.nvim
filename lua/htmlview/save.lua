local M = {}
local api = vim.api

function M.open(s, path, reply)
  local buf = api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  api.nvim_buf_set_lines(buf, 0, -1, false, { path })
  local width = math.min(vim.o.columns - 4, math.max(64, vim.fn.strdisplaywidth(path) + 6))
  local win = api.nvim_open_win(buf, true, {
    relative = "editor", row = math.floor(vim.o.lines * 0.35),
    col = math.floor((vim.o.columns - width) / 2), width = width, height = 1,
    style = "minimal", border = "rounded", title = " 保存下载文件 ",
    footer = " Enter 保存 · Esc 取消 ", zindex = 120,
  })
  vim.wo[win].wrap = false
  vim.bo[buf].filetype = "htmlview_save"
  local done, timer, confirmed
  local function finish(value)
    if done then return end
    done, s.cancel_save = true, nil
    if timer and not timer:is_closing() then timer:stop(); timer:close() end
    if api.nvim_get_current_win() == win then vim.cmd("stopinsert") end
    if api.nvim_win_is_valid(win) then pcall(api.nvim_win_close, win, true) end
    reply(value)
  end
  local function cancel() finish(nil) end
  s.cancel_save = cancel
  local function submit()
    local value = api.nvim_buf_get_lines(buf, 0, 1, false)[1]
    if value == "" then return cancel() end
    if not value:match("^%a:[/\\]") or value:sub(3):find('[:*?"<>|%c]')
      or api.nvim_buf_line_count(buf) ~= 1 or vim.fn.isdirectory(value) == 1
      or vim.fn.isdirectory(vim.fs.dirname(value)) ~= 1 then
      api.nvim_win_set_config(win, { title = " 请输入有效的完整文件路径 " })
      return
    end
    if vim.uv.fs_stat(value) and confirmed ~= value then
      confirmed = value
      api.nvim_win_set_config(win, { title = " 文件已存在，再按 Enter 确认覆盖 " })
      return
    end
    finish(value)
  end
  local function map(key, fn)
    vim.keymap.set({ "i", "n" }, key, fn, { buffer = buf, silent = true, nowait = true })
  end
  map("<CR>", submit)
  map("<Esc>", cancel)
  map("<C-c>", cancel)
  api.nvim_create_autocmd("WinClosed", {
    pattern = tostring(win), once = true, callback = function() vim.schedule(cancel) end,
  })
  timer = vim.defer_fn(function()
    if not done then cancel(); vim.notify("下载已超时取消") end
  end, 120000)
  vim.cmd("startinsert!")
end

return M
