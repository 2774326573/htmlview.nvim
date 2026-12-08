vim.cmd("runtime plugin/htmlview.lua")
local hv = require("htmlview")
hv.setup({ keymaps = false })

-- Verify commands are registered
local cmds = vim.api.nvim_get_commands({})
assert(cmds.HtmlToMd, ":HtmlToMd not registered")
assert(cmds.ImgView, ":ImgView not registered")
assert(cmds.WebSearch, ":WebSearch not registered")

-- Verify script path resolves relative to plugin root
assert(vim.fn.filereadable(hv._script_path()) == 1, "script missing: " .. hv._script_path())

-- Link & image extraction and relative URL resolution
local m1 = hv._extract_link_at("See [Next](page2.html) and ![Pic](img/a.png)", 8)
assert(m1 and m1.target == "page2.html" and not m1.is_image, "expected page2.html link")
local m2 = hv._extract_link_at("See [Next](page2.html) and ![Pic](img/a.png)", 35)
assert(m2 and m2.target == "img/a.png" and m2.is_image, "expected img/a.png image")
assert(
  hv._resolve_target("/wiki/Qt", "https://en.wikipedia.org/wiki/C++") == "https://en.wikipedia.org/wiki/Qt",
  "relative root URL resolution failed"
)

-- Local two-page navigation + history back/forward
local dir = vim.fn.tempname()
vim.fn.mkdir(dir, "p")
local p1 = dir .. "/p1.html"
local p2 = dir .. "/p2.html"
vim.fn.writefile({
  '<html><body><article><h1>Page One</h1><p>Go to <a href="p2.html">Page Two</a> for more details.</p></article></body></html>',
}, p1)
vim.fn.writefile({
  "<html><body><article><h1>Destination</h1><p>Unique Destination Body for extraction.</p></article></body></html>",
}, p2)

hv.open(p1)
assert(vim.wait(8000, function() return vim.bo.filetype == "markdown" end, 20), "p1 did not open")
local preview_buf = vim.api.nvim_get_current_buf()
local lines1 = table.concat(vim.api.nvim_buf_get_lines(preview_buf, 0, -1, false), "\n")
assert(lines1:find("Page One", 1, true), "p1 missing title: " .. lines1)
assert(lines1:find("p2.html", 1, true), "p1 missing link: " .. lines1)

for i, l in ipairs(vim.api.nvim_buf_get_lines(preview_buf, 0, -1, false)) do
  if l:find("p2.html", 1, true) then
    vim.api.nvim_win_set_cursor(0, { i, 0 })
    break
  end
end

hv.follow_link()
assert(vim.wait(8000, function()
  local t = table.concat(vim.api.nvim_buf_get_lines(preview_buf, 0, -1, false), "\n")
  return t:find("Unique Destination Body", 1, true) ~= nil
end, 20), "follow_link did not navigate to p2")
assert(vim.api.nvim_get_current_buf() == preview_buf, "should reuse preview buffer")
assert(vim.b[preview_buf].htmlview_state.index == 2, "history index should be 2")

hv.back()
assert(vim.wait(8000, function()
  local t = table.concat(vim.api.nvim_buf_get_lines(preview_buf, 0, -1, false), "\n")
  return t:find("Page One", 1, true) ~= nil and not t:find("Unique Destination Body", 1, true)
end, 20), "back() did not restore p1")
assert(vim.b[preview_buf].htmlview_state.index == 1, "history index should be 1")

hv.forward()
assert(vim.wait(8000, function()
  local t = table.concat(vim.api.nvim_buf_get_lines(preview_buf, 0, -1, false), "\n")
  return t:find("Unique Destination Body", 1, true) ~= nil
end, 20), "forward() did not restore p2")
assert(vim.b[preview_buf].htmlview_state.index == 2, "history index should be 2 again")

vim.fn.delete(dir, "rf")
print("PASS: htmlview.nvim standalone smoke test")
