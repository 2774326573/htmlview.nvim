-- Persistent bookmarks store for htmlview.nvim.
local M = {}

local function store_path()
  return vim.fs.normalize(vim.fn.stdpath("data") .. "/htmlview/bookmarks.json")
end

M._store_path = store_path

---@return { url: string, title: string, added_at?: string }[]
function M.list()
  local path = store_path()
  if vim.fn.filereadable(path) ~= 1 then
    return {}
  end
  local lines = vim.fn.readfile(path)
  local ok, data = pcall(vim.json.decode, table.concat(lines, "\n"))
  if ok and type(data) == "table" then
    return data
  end
  return {}
end

local function save(items)
  local path = store_path()
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  local encoded = vim.json.encode(items)
  vim.fn.writefile({ encoded }, path)
end

---@param url string
---@return boolean
function M.has(url)
  if not url or url == "" then
    return false
  end
  for _, item in ipairs(M.list()) do
    if item.url == url then
      return true
    end
  end
  return false
end

---@param url string
---@param title? string
---@return boolean added  true if added, false if removed
function M.toggle(url, title)
  local items = M.list()
  for i, item in ipairs(items) do
    if item.url == url then
      table.remove(items, i)
      save(items)
      return false
    end
  end
  table.insert(items, 1, {
    url = url,
    title = (title and title ~= "") and title or url,
    added_at = os.date("%Y-%m-%d %H:%M"),
  })
  save(items)
  return true
end

---@return string
function M.render_markdown()
  local items = M.list()
  local out = { "# Bookmarks", "" }
  if #items == 0 then
    table.insert(out, "_暂无书签。浏览网页时按 `m` 收藏当前页。_")
    return table.concat(out, "\n") .. "\n"
  end
  table.insert(out, "按 `f` 选择标签或 `<CR>` 打开书签，按 `H` 返回上一页。")
  table.insert(out, "")
  for i, item in ipairs(items) do
    local safe_title = tostring(item.title or item.url):gsub("%[", "("):gsub("%]", ")")
    local date_str = item.added_at and (" `" .. item.added_at .. "`") or ""
    table.insert(out, string.format("%d. [%s](%s)%s", i, safe_title, item.url, date_str))
  end
  return table.concat(out, "\n") .. "\n"
end

return M
