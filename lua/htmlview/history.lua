-- Persistent browsing history store for htmlview.nvim WebView2 browser.
local M = {}

local MAX_ITEMS = 100

local function store_path()
  return vim.fs.normalize(vim.fn.stdpath("data") .. "/htmlview/browser_history.json")
end

M._store_path = store_path

local function is_ignored(url)
  if type(url) ~= "string" then
    return true
  end
  local trimmed = vim.trim(url)
  if trimmed == "" or trimmed == "about:blank" or trimmed == "htmlview://home" then
    return true
  end
  if trimmed:match("/demo%.html$") or trimmed:match("^file:///.*launch%.html") then
    return true
  end
  return not (trimmed:match("^https?://") or trimmed:match("^file://"))
end

---@return { url: string, title?: string, visited_at?: string }[]
function M.list()
  local path = store_path()
  if vim.fn.filereadable(path) ~= 1 then
    return {}
  end
  local ok_read, lines = pcall(vim.fn.readfile, path)
  if not ok_read or not lines or #lines == 0 then
    return {}
  end
  local ok, data = pcall(vim.json.decode, table.concat(lines, "\n"))
  if ok and type(data) == "table" then
    return data
  end
  return {}
end

local function save(items)
  local path = store_path()
  pcall(vim.fn.mkdir, vim.fn.fnamemodify(path, ":h"), "p")
  local ok, encoded = pcall(vim.json.encode, items)
  if ok then
    pcall(vim.fn.writefile, { encoded }, path)
  end
end

---@return string|nil
function M.last_url()
  local items = M.list()
  return items[1] and items[1].url or nil
end

---@param url string
---@param title? string
function M.record(url, title)
  if is_ignored(url) then
    return
  end
  url = vim.trim(url)
  local items = M.list()
  local prev_title
  for i = #items, 1, -1 do
    if items[i].url == url then
      prev_title = prev_title or items[i].title
      table.remove(items, i)
    end
  end
  local clean_title = (type(title) == "string" and vim.trim(title) ~= "") and vim.trim(title) or prev_title
  table.insert(items, 1, {
    url = url,
    title = clean_title,
    visited_at = os.date("%Y-%m-%d %H:%M"),
  })
  while #items > MAX_ITEMS do
    table.remove(items)
  end
  save(items)
end

function M.clear()
  save({})
end

---@param open_fn fun(url: string)
function M.pick(open_fn)
  local items = M.list()
  if #items == 0 then
    vim.notify("HTMLView · 暂无浏览历史记录", vim.log.levels.INFO)
    return
  end
  vim.ui.select(items, {
    prompt = ("浏览历史 · %d"):format(#items),
    format_item = function(item)
      local label = (item.title and item.title ~= "") and item.title or item.url
      local time = item.visited_at and ("  [" .. item.visited_at .. "]") or ""
      if label == item.url then
        return item.url .. time
      end
      return ("%s  ·  %s%s"):format(label, item.url, time)
    end,
  }, function(choice)
    if choice and choice.url then
      vim.schedule(function()
        open_fn(choice.url)
      end)
    end
  end)
end

return M
