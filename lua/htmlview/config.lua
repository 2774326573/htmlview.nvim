local M = {}

M.defaults = {
  -- Optional explicit Python executable path; nil auto-detects user PATH Python.
  python = nil,
  -- Boolean or function(): boolean. When true, blocks network fetches and web search.
  offline = function()
    local val = tostring(vim.env.NVIM_OFFLINE or ""):lower()
    return val == "1" or val == "true" or val == "yes"
  end,
  -- HTML extraction backend: "auto" (trafilatura -> bs4 -> stdlib), "trafilatura", "bs4", "stdlib"
  backend = "auto",
  search = {
    -- "auto" (GUI browser defaults to Bing; Markdown fallback tries google -> bing), "bing", "google", "ddg", "wiki"
    engine = "auto",
    limit = 10,
  },
  browser = {
    -- Prefer the embedded graphical browser when available; falls back to Markdown view otherwise.
    default = true,
  },
  -- Set to false to disable default global keymaps (e.g. when defining `keys` in lazy.nvim).
  keymaps = {
    preview_buffer = "<leader>mh",
    prompt = "<leader>mH",
    image = "<leader>mi",
    search = "<leader>ms",
  },
}

M._current = vim.deepcopy(M.defaults)

function M.setup(opts)
  M._current = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
  if opts and opts.keymaps == false then
    M._current.keymaps = false
  end
  return M._current
end

function M.get()
  return M._current
end

function M.is_offline()
  local off = M._current.offline
  if type(off) == "function" then
    local ok, res = pcall(off)
    return ok and res == true
  end
  return off == true
end

return M
