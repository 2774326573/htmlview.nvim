-- In a fresh Windows WezTerm session with the companion extension installed:
-- :luafile tests/chrome_extension_windows.lua
local uv = vim.uv
local server = assert(uv.new_tcp())
assert(server:bind("127.0.0.1", 0))
local url = "http://127.0.0.1:" .. server:getsockname().port .. "/"
local html = [[<!doctype html><meta charset="utf-8"><title>HTMLView test</title>
<body style="height:7000px">
<a href="#jump" onclick="document.title='Selected';return false">Test-link</a>
<button onclick="location.href='/next'">Next</button>
<p>云湖[1] 第一处</p><div>云湖[1] 第二处</div>
<input placeholder="hello">
<video controls muted></video>
<script>
// A live video with no microphone, network requests or audio track.
const canvas = document.createElement("canvas");
const ctx = canvas.getContext("2d");
document.querySelector("video").srcObject = canvas.captureStream(15);
setInterval(() => ctx.fillRect(0,0,4,4), 60);
if(location.pathname==='/next') document.title='Next page';
</script></body>]]
assert(server:listen(8,function()
  local client = assert(uv.new_tcp())
  server:accept(client)
  client:read_start(function(_,data)
    client:read_stop()
    if not data then return client:close() end
    client:write("HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nConnection: close\r\nContent-Length: "
      .. #html .. "\r\n\r\n" .. html, function() client:close() end)
  end)
end))

local buf
local function expect(label, test)
  for _ = 1, 105 do
    coroutine.yield()
    assert(vim.api.nvim_buf_is_valid(buf), "browser closed: " .. label)
    if test(vim.b[buf].htmlview_browser or {}) then return end
  end
  error("Timed out: " .. label)
end

local function run()
  vim.cmd("Chrome " .. url)
  buf = vim.api.nvim_get_current_buf()
  expect("Native Messaging", function(s) return s.extension and s.projected and s.chromeTitle == "HTMLView test" end)
  vim.cmd("normal fs")
  expect("letter hint", function(s) return s.chromeTitle == "Selected" end)
  local prompt = vim.ui.input
  vim.ui.input = function(_, cb) cb("云湖[1]") end
  local ok, err = pcall(vim.cmd, "normal /")
  vim.ui.input = prompt
  assert(ok, err)
  expect("literal Unicode find", function(s) return s.matches == 2 and s.match == 1 end)
  vim.cmd("normal n")
  expect("next", function(s) return s.match == 2 end)
  vim.cmd("normal N")
  expect("previous", function(s) return s.match == 1 end)
  vim.cmd("normal " .. vim.keycode("<Esc>"))
  expect("clear", function(s) return s.matches == 0 end)
  vim.cmd("normal 3j")
  expect("counted scroll", function(s) return s.scrollY == 192 end)
  vim.cmd("normal gg")
  expect("top", function(s) return s.scrollY == 0 end)
  vim.cmd("normal gp")
  expect("play", function(s) return s.paused == false end)
  vim.cmd("normal gp")
  expect("pause", function(s) return s.paused == true end)
  vim.cmd("normal gm")
  expect("mute toggle", function(s) return s.muted == false end)
  vim.cmd("normal fa")
  expect("URL after navigation", function(s) return s.url == url .. "next" and s.chromeTitle == "Next page" end)
  vim.cmd('normal "zyy')
  assert(vim.fn.getreg("z") == url .. "next")
  vim.cmd("normal H")
  expect("history", function(s) return s.url == url end)
  vim.cmd("normal L")
  expect("forward", function(s) return s.url == url .. "next" and s.chromeTitle == "Next page" end)
  vim.cmd("normal gi")
  expect("focus input", function(s) return s.webFocused end)
  vim.cmd("normal q")
  coroutine.yield()
  assert(not vim.api.nvim_buf_is_valid(buf))
end

local co = coroutine.create(run)
local function step()
  local ok, err = coroutine.resume(co)
  if ok and coroutine.status(co) ~= "dead" then return vim.defer_fn(step, 100) end
  server:close()
  if not ok then error(err) end
  print("PASS: HTMLView Chrome extension integration")
end
step()
