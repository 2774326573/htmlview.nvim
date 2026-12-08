local M = {}

function M.check()
  local hv = require("htmlview")
  local cfg = require("htmlview.config")
  vim.health.start("htmlview.nvim")

  local script = hv._script_path()
  if vim.fn.filereadable(script) == 1 then
    vim.health.ok("converter script: " .. script)
  else
    vim.health.error("converter script missing: " .. script)
  end

  local py = hv._python_exe()
  if vim.fn.executable(py) == 1 then
    vim.health.ok("python: " .. py)
    local res = vim.system({
      py,
      "-c",
      "import importlib.util as u; print(int(bool(u.find_spec('trafilatura'))), int(bool(u.find_spec('bs4'))))",
    }, { text = true }):wait(3000)
    if res.code == 0 and res.stdout then
      local has_traf, has_bs4 = res.stdout:match("(%d)%s+(%d)")
      if has_traf == "1" then
        vim.health.ok("trafilatura installed (primary web extractor)")
      else
        vim.health.info("trafilatura not installed (optional: pip install trafilatura)")
      end
      if has_bs4 == "1" then
        vim.health.ok("beautifulsoup4 installed (fallback extractor & search parser)")
      else
        vim.health.warn("beautifulsoup4 not installed (web search requires bs4; pip install beautifulsoup4)")
      end
    end
  else
    vim.health.error("python executable not found: " .. tostring(py))
  end

  if cfg.is_offline() then
    vim.health.info("offline mode: enabled (web fetch and search blocked)")
  else
    vim.health.ok("offline mode: disabled (web fetch and search enabled)")
  end
end

return M
