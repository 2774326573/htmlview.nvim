local M = {}
local serial = 0

local function translate(text, done)
  local ok, engine = pcall(require, "qtranslate")
  if not ok or vim.env.NVIM_TRANSLATE_BACKEND ~= "ctranslate2" then
    return done(nil, "请先启用本地 CTranslate2 翻译")
  end
  engine.translate(text, done)
end

function M.cancel(s)
  s.translation = nil
  if s.retry then
    s.retry:stop()
    s.retry:close()
    s.retry = nil
  end
end

function M.begin(s, send, reset)
  M.cancel(s)
  serial = serial + 1
  if not reset then
    s.translation = { id = serial, deadline = vim.uv.now() + 600000 }
    vim.notify("HTMLView · 正在离线翻译，gT 恢复原文")
  end
  send("translations", { id = serial, op = reset and "reset" or "start" })
end

function M.event(s, event, send)
  if event.cancelTranslations then M.cancel(s) end
  if event.translateSelection then
    local text = event.translateSelection
    if #text > 4000 then return vim.notify("请选取较短的段落", vim.log.levels.WARN) end
    translate(text, function(result, err)
      if vim.api.nvim_buf_is_valid(s.buf) then
        vim.notify(result or err or "翻译失败", nil, { title = "HTMLView · 划词翻译" })
      end
    end)
  end
  local run = s.translation
  if not run or run.id ~= event.translationId then return end
  local function advance(result)
    if s.translation ~= run then return end
    if vim.uv.now() >= run.deadline then return M.cancel(s) end
    send("translations", { op = "next", id = run.id, result = result })
  end
  local text = event.paragraph
  if type(text) ~= "string" then return M.cancel(s) end
  if text == "" then
    if not run.idle then
      run.idle = vim.uv.now()
      vim.notify("HTMLView · 暂无更多段落，继续检查新内容 60 秒")
    end
    if vim.uv.now() - run.idle >= 60000 then return M.cancel(s) end
    s.retry = vim.defer_fn(function()
      if s.translation == run then s.retry = nil; advance() end
    end, 2000)
    return
  end
  run.idle = nil
  translate(text, function(result, err)
    if s.translation ~= run then return end
    if not result then
      M.cancel(s)
      return vim.notify(err or "翻译失败", vim.log.levels.WARN)
    end
    advance(result)
  end)
end

return M
