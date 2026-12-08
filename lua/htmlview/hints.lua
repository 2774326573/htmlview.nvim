-- Vimium-style link hints for htmlview.nvim preview buffers.
local M = {}

local HINT_CHARS = "sadfjklewcmpgh"
local NS = vim.api.nvim_create_namespace("htmlview_hints")

---Generate prefix-free hint labels for `count` links.
---@param count integer
---@return string[]
function M._generate_labels(count)
  if count <= 0 then
    return {}
  end
  local chars = {}
  for i = 1, #HINT_CHARS do
    chars[i] = HINT_CHARS:sub(i, i)
  end
  local base = #chars
  if count <= base then
    local out = {}
    for i = 1, count do
      out[i] = chars[i]
    end
    return out
  end
  -- Two-character labels guarantee prefix-free unambiguous selection up to base*base links.
  local out = {}
  for i = 1, base do
    for j = 1, base do
      table.insert(out, chars[i] .. chars[j])
      if #out >= count then
        return out
      end
    end
  end
  return out
end

---Collect all links/images inside a slice of lines.
---@param lines string[]
---@param start_row integer 1-based buffer row of lines[1]
---@param extract_all fun(line: string): table[]
---@return table[]
function M._collect_links(lines, start_row, extract_all)
  local found = {}
  for idx, line in ipairs(lines) do
    local row = start_row + idx - 1
    for _, m in ipairs(extract_all(line)) do
      table.insert(found, {
        row = row,
        col = m.s, -- 1-based byte column
        target = m.target,
        is_image = m.is_image,
      })
    end
  end
  return found
end

local function clear_hints(buf)
  if vim.api.nvim_buf_is_valid(buf) then
    vim.api.nvim_buf_clear_namespace(buf, NS, 0, -1)
  end
end

local function render_hints(buf, items, prefix)
  clear_hints(buf)
  for _, item in ipairs(items) do
    if prefix == "" or item.label:sub(1, #prefix) == prefix then
      local remaining = item.label:sub(#prefix + 1)
      local virt = {}
      if #prefix > 0 then
        table.insert(virt, { prefix:upper(), "Comment" })
      end
      table.insert(virt, { " " .. remaining:upper() .. " ", "IncSearch" })
      pcall(vim.api.nvim_buf_set_extmark, buf, NS, item.row - 1, math.max(0, item.col - 1), {
        virt_text = virt,
        virt_text_pos = "inline",
        priority = 200,
      })
    end
  end
  vim.cmd("redraw")
end

---Activate Vimium-style link hints in the current window.
---@param extract_all fun(line: string): table[]
---@param on_pick fun(item: { row: integer, col: integer, target: string, is_image: boolean })
function M.pick(extract_all, on_pick)
  local win = vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_win_get_buf(win)
  local top = vim.fn.line("w0")
  local bot = vim.fn.line("w$")
  local lines = vim.api.nvim_buf_get_lines(buf, top - 1, bot, false)

  local items = M._collect_links(lines, top, extract_all)
  if #items == 0 then
    vim.notify("htmlview: 当前屏幕内没有可点击的链接", vim.log.levels.INFO)
    return
  end

  local labels = M._generate_labels(#items)
  for i, item in ipairs(items) do
    item.label = labels[i]
  end

  local prefix = ""
  local ok_loop, err = pcall(function()
    while true do
      render_hints(buf, items, prefix)
      local ok_ch, ch = pcall(vim.fn.getcharstr)
      if not ok_ch or not ch or ch == "" or ch == "\27" or ch == "\3" then
        return
      end
      if ch == "\8" or ch == "\127" then
        prefix = prefix:sub(1, math.max(0, #prefix - 1))
      else
        local key = ch:lower()
        local next_prefix = prefix .. key
        local exact = nil
        local matches = 0
        for _, item in ipairs(items) do
          if item.label == next_prefix then
            exact = item
            matches = matches + 1
          elseif item.label:sub(1, #next_prefix) == next_prefix then
            matches = matches + 1
          end
        end
        if exact and matches == 1 then
          clear_hints(buf)
          pcall(vim.api.nvim_win_set_cursor, win, { exact.row, math.max(0, exact.col - 1) })
          on_pick(exact)
          return
        elseif matches > 0 then
          prefix = next_prefix
        end
      end
    end
  end)

  clear_hints(buf)
  vim.cmd("redraw")
  if not ok_loop then
    vim.notify("htmlview hints error: " .. tostring(err), vim.log.levels.ERROR)
  end
end

return M
