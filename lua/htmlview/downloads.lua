local M = {}
local entries, win, buf = {}

local function visible()
  return win and vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == buf
end

local function render()
  if not visible() then return end
  local lines = {}
  for _, item in ipairs(entries) do
    lines[#lines + 1] = "  " .. item.status .. "  ·  " .. vim.fs.basename(item.path)
    lines[#lines + 1] = "    " .. item.path
  end
  if #lines == 0 then lines[1] = "  本次会话暂无下载" end
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(buf, -1, 0, -1)
  for i, item in ipairs(entries) do
    local hl = item.status == "已完成" and "DiagnosticOk" or item.finished and "DiagnosticWarn" or "Title"
    vim.api.nvim_buf_add_highlight(buf, -1, hl, 2*i-2, 0, -1)
    vim.api.nvim_buf_add_highlight(buf, -1, "Comment", 2*i-1, 0, -1)
  end
end

function M.open()
  if visible() then return vim.api.nvim_set_current_win(win) end
  local width = math.min(86, vim.o.columns - 4)
  local height = math.min(12, vim.o.lines - 5)
  buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  win = vim.api.nvim_open_win(buf, true, {
    relative = "editor", width = width, height = height,
    row = math.floor((vim.o.lines-height)/3), col = math.floor((vim.o.columns-width)/2),
    border = "rounded", style = "minimal", title = " 下载 · 本次会话 ",
    footer = " Enter 打开所在目录   y 复制路径   q/Esc 关闭 ",
  })
  vim.wo[win].wrap = false
  local function selected()
    return entries[math.ceil(vim.api.nvim_win_get_cursor(win)[1]/2)]
  end
  local function map(key, fn)
    vim.keymap.set("n", key, fn, { buffer = buf, silent = true, nowait = true })
  end
  for _, key in ipairs({ "q", "<Esc>" }) do
    map(key, function() vim.api.nvim_win_close(win, true) end)
  end
  map("<CR>", function()
    local item = selected()
    if item then vim.ui.open(vim.fs.dirname(item.path)) end
  end)
  map("y", function()
    local item = selected()
    if item then vim.fn.setreg("+", item.path) end
  end)
  render()
end

function M.update(item, active)
  local found = false
  for i, old in ipairs(entries) do
    if old.id == item.id then entries[i], found = item, true; break end
  end
  if not found then table.insert(entries, 1, item) end
  if #entries > 100 then table.remove(entries) end
  if item.initial and active and vim.bo.filetype ~= "htmlview_save" and not visible() then
    M.open()
  elseif visible() then
    render()
  elseif item.finished then
    vim.notify(item.status .. " · " .. item.path)
  end
end

return M
