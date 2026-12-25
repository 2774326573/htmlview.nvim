-- Run in an otherwise idle WezTerm Neovim session with :luafile tests/browser_windows.lua
-- Only a short-lived HTTP server on loopback is used. No internet access is needed.
local uv = vim.uv
local server = assert(uv.new_tcp())
assert(server:bind("127.0.0.1", 0))
local url = "http://127.0.0.1:" .. server:getsockname().port .. "/"
local html = [[<!DOCTYPE html><meta charset="utf-8"><body style="height:6000px">
  <a href="#sample" onclick="document.title='hint selected';return false">VimTest</a>
  <p>VimTest</p><input><button onclick="document.title=document.querySelector('input').value+' '+scrollY">Test</button>
  <script>
    window.scrollTo(0, 400);
    document.querySelector('input').value='测试';
    document.querySelector('button').click();
  </script></body>]]
assert(server:listen(8, function()
  local client = assert(uv.new_tcp())
  server:accept(client)
  client:read_start(function()
    client:read_stop()
    client:write("HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nConnection: close\r\nContent-Length: "
      .. #html .. "\r\n\r\n" .. html, function() client:close() end)
  end)
end))

local buf
local function check(label, predicate)
  local state
  for _ = 1, 90 do
    coroutine.yield()
    assert(vim.api.nvim_buf_is_valid(buf), "browser closed during " .. label)
    state = vim.b[buf].htmlview_browser or {}
    if predicate(state) then return state end
  end
  error(label .. " failed " .. vim.inspect(state))
end

local function run()
  local old = vim.o.titlestring
  vim.cmd("Browser")
  buf = vim.api.nvim_get_current_buf()
  local home = check("home", function(s) return s.loaded and s.attached and s.shown and s.visible end)
  vim.cmd("vertical resize -8")
  check("resize", function(s) return s.bounds and s.bounds.W < home.bounds.W end)
  vim.cmd("tabnew")
  check("hide", function(s) return s.visible == false end)
  vim.cmd("tabclose")
  check("restore", function(s) return s.visible end)
  local function prompt(key, value)
    local input, called = vim.ui.input, false
    vim.ui.input = function(_, callback) called = true; callback(value) end
    local ok, err = pcall(vim.cmd, "normal " .. key)
    vim.ui.input = input
    assert(ok and called, err or "Neovim input was not used")
  end
  prompt("o", url)
  check("HTTP, JS, Unicode, scroll", function(s) return s.title == "测试 400" end)
  vim.cmd("normal H")
  check("history back", function(s) return s.title == home.title end)
  vim.cmd("normal L")
  check("history forward", function(s) return s.title == "测试 400" end)
  vim.cmd("normal gg")
  check("top", function(s) return s.scrollY == 0 end)
  vim.cmd("normal 3j")
  check("counted scroll", function(s) return s.scrollY == 192 end)
  vim.cmd("normal G")
  check("end", function(s) return s.scrollY > 1500 end)
  vim.cmd("normal gg")
  check("top again", function(s) return s.scrollY == 0 end)
  vim.cmd("normal fs")
  check("follow hint", function(s) return s.title == "hint selected" end)
  prompt("/", "VimTest")
  local first = check("find", function(s) return s.matches == 2 and s.match and s.match >= 0 end)
  vim.cmd("normal n")
  check("find next", function(s) return s.match ~= first.match end)
  vim.cmd("normal N")
  check("find previous", function(s) return s.match == first.match end)
  vim.cmd("normal " .. vim.keycode("<Esc>"))
  vim.cmd('normal "zyy')
  assert(vim.fn.getreg("z") == url, "URL yank failed")
  vim.cmd("normal gi")
  check("input focus", function(s) return s.webFocused end)
  vim.cmd("normal K")
  check("native context menu", function(s) return (s.menuItems or 0) > 0 end)
  vim.cmd("normal q")
  coroutine.yield()
  assert(not vim.api.nvim_buf_is_valid(buf) and vim.o.titlestring == old, "cleanup failed")
end

local co = coroutine.create(run)
local function step()
  local ok, err = coroutine.resume(co)
  if ok and coroutine.status(co) ~= "dead" then return vim.defer_fn(step, 100) end
  server:close()
  if not ok then error(err) end
  print("PASS: HTMLView Windows browser")
end
step()
