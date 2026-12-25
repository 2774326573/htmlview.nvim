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
    -- Initial split side: "right" or "left".
    split = "right",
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

local VALID_SEARCH_ENGINES = {
  auto = true,
  bing = true,
  google = true,
  ddg = true,
  wiki = true,
}

M.search_engines = { "bing", "google", "ddg", "wiki", "auto" }

function M.search_engine()
  local search = M._current.search or {}
  local eng = tostring(search.engine or "auto"):lower()
  return VALID_SEARCH_ENGINES[eng] and eng or "auto"
end

function M.set_search_engine(engine)
  local eng = vim.trim(tostring(engine or "")):lower()
  if not VALID_SEARCH_ENGINES[eng] then
    return false, "Unsupported search engine: " .. eng .. " (expected: bing, google, ddg, wiki, auto)"
  end
  M._current.search = M._current.search or {}
  M._current.search.engine = eng
  return true, eng
end

function M.toggle_search_engine()
  local current = M.search_engine()
  local next_eng = (current == "google") and "bing" or "google"
  M.set_search_engine(next_eng)
  return next_eng
end

return M
