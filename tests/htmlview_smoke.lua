vim.cmd("runtime plugin/htmlview.lua")
local hv = require("htmlview")
local hints = require("htmlview.hints")
local bookmarks = require("htmlview.bookmarks")
local cookies = require("htmlview.cookies")

hv.setup({ keymaps = false })

-- Commands registered
local cmds = vim.api.nvim_get_commands({})
assert(cmds.HtmlToMd, ":HtmlToMd not registered")
assert(cmds.ImgView, ":ImgView not registered")
assert(cmds.Browser, ":Browser not registered")
local browser = require("htmlview.browser")
local open, received = browser.open, nil
browser.open = function(url) received = url end
vim.cmd("Browser https://example.com/watch?v=123&start=30")
assert(received == "https://example.com/watch?v=123&start=30", "URL query was expanded by Neovim")
assert(browser.search_url("neovim tutorial") == "https://www.bing.com/search?q=neovim%20tutorial", "default GUI search should use bing")
assert(browser.search_url("neovim tutorial", "google") == "https://www.google.com/search?q=neovim%20tutorial", "google engine override failed")
local avail = browser.available
browser.available = function() return true end
received = nil
hv.search("neovim tutorial")
assert(received == "https://www.bing.com/search?q=neovim%20tutorial", "search should prefer GUI browser when available")
received = nil
hv.search("neovim tutorial", { engine = "google" })
assert(received == "https://www.google.com/search?q=neovim%20tutorial", "search engine override should propagate to GUI browser")
received = nil
hv.open("https://example.com/page")
assert(received == "https://example.com/page", "open URL should prefer GUI browser when available")
browser.available = avail
browser.open = open
assert(cmds.WebSearch, ":WebSearch not registered")
assert(cmds.SearchEngine, ":SearchEngine not registered")
vim.cmd("SearchEngine")
assert(require("htmlview.config").search_engine() == "google", ":SearchEngine should toggle auto/bing -> google")
vim.cmd("SearchEngine")
assert(require("htmlview.config").search_engine() == "bing", ":SearchEngine should toggle google -> bing")
vim.cmd("SearchEngine ddg")
assert(require("htmlview.config").search_engine() == "ddg", ":SearchEngine ddg failed")
vim.cmd("SearchEngine auto")
assert(require("htmlview.config").search_engine() == "auto", ":SearchEngine auto failed")
assert(cmds.HtmlCookieSet, ":HtmlCookieSet not registered")
assert(cmds.HtmlCookieList, ":HtmlCookieList not registered")
assert(cmds.HtmlCookieClear, ":HtmlCookieClear not registered")

-- Per-domain local cookie store (header parsing, subdomain lookup, clear)
local test_domain = "htmlview-smoke-test.example"
local ok_c, cpath = cookies.set(test_domain, "Cookie: sid=xyz789; theme=dark")
assert(ok_c and vim.fn.filereadable(cpath) == 1, "cookie set failed: " .. tostring(cpath))
assert(cookies.find_for_url("https://sub." .. test_domain .. "/page") == cpath, "subdomain cookie lookup failed")
assert(vim.tbl_contains(cookies.list(), test_domain), "cookie list missing test domain")
assert(cookies.clear(test_domain) == 1, "cookie clear failed")
assert(cookies.find_for_url("https://" .. test_domain .. "/") == nil, "cookie not removed")

-- Script path resolves relative to plugin root
assert(vim.fn.filereadable(hv._script_path()) == 1, "script missing: " .. hv._script_path())

-- Link hints label generation (single & two-char prefix-free)
local l5 = hints._generate_labels(5)
assert(#l5 == 5 and l5[1] == "s" and l5[2] == "a", "unexpected single-char hint labels")
local l20 = hints._generate_labels(20)
assert(#l20 == 20 and #l20[1] == 2 and #l20[20] == 2, "expected 2-char prefix-free hint labels")
local seen_l = {}
for _, lbl in ipairs(l20) do
  assert(not seen_l[lbl], "duplicate hint label: " .. lbl)
  seen_l[lbl] = true
end

-- Omnibox classification
assert(hv._classify_omnibox("https://neovim.io").kind == "url")
assert(hv._classify_omnibox("neovim.io").value == "https://neovim.io")
assert(hv._classify_omnibox("en.wikipedia.org/wiki/Qt").value == "https://en.wikipedia.org/wiki/Qt")
assert(hv._classify_omnibox("Neovim tutorial").kind == "search")

-- Link & image extraction and relative URL resolution
local m1 = hv._extract_link_at("See [Next](page2.html) and ![Pic](img/a.png)", 8)
assert(m1 and m1.target == "page2.html" and not m1.is_image, "expected page2.html link")
local m2 = hv._extract_link_at("See [Next](page2.html) and ![Pic](img/a.png)", 35)
assert(m2 and m2.target == "img/a.png" and m2.is_image, "expected img/a.png image")
assert(
  hv._resolve_target("/wiki/Qt", "https://en.wikipedia.org/wiki/C++") == "https://en.wikipedia.org/wiki/Qt",
  "relative root URL resolution failed"
)

-- Buffer-wide image discovery & Windows backslash normalization for open_external
local img_buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_lines(img_buf, 0, -1, false, {
  "# Title",
  "No image on this line",
  "Here is ![Logo](https://example.com/logo.png)",
})
local imgs = hv._collect_buffer_images(img_buf)
assert(#imgs == 1 and imgs[1].target == "https://example.com/logo.png", "buffer image discovery failed")
vim.api.nvim_buf_delete(img_buf, { force = true })

-- Local two-page navigation + history back/forward + bookmarks + winbar + jump_link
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
assert(vim.wo.winbar:find("p1.html", 1, true) ~= nil, "winbar missing page title: " .. tostring(vim.wo.winbar))

hv.jump_link(1)
hv.follow_link()
assert(vim.wait(8000, function()
  local t = table.concat(vim.api.nvim_buf_get_lines(preview_buf, 0, -1, false), "\n")
  return t:find("Unique Destination Body", 1, true) ~= nil
end, 20), "follow_link did not navigate to p2")
assert(vim.api.nvim_get_current_buf() == preview_buf, "should reuse preview buffer")
assert(vim.b[preview_buf].htmlview_state.index == 2, "history index should be 2")

-- Toggle bookmark on p2 & open bookmarks page
local was_bookmarked = bookmarks.has(vim.fs.normalize(p2))
hv.toggle_bookmark()
assert(bookmarks.has(vim.fs.normalize(p2)) == not was_bookmarked, "bookmark toggle failed")
hv.open_bookmarks()
local bm_txt = table.concat(vim.api.nvim_buf_get_lines(preview_buf, 0, -1, false), "\n")
assert(bm_txt:find("# Bookmarks", 1, true), "bookmarks page did not render")
assert(vim.b[preview_buf].htmlview_state.index == 3, "bookmarks should push history index 3")

-- Clean up test bookmark
hv.back()
assert(vim.wait(8000, function()
  return vim.b[preview_buf].htmlview_state.index == 2
end, 20), "back from bookmarks failed")
hv.toggle_bookmark()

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
print("PASS: htmlview.nvim Vimium browser smoke test")
