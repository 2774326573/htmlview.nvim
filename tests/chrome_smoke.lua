-- Tests use disposable bookmark fixtures and never launch Chrome.
vim.cmd("runtime plugin/htmlview.lua")
require("htmlview").setup({keymaps=false, offline=false, chrome={domains={"google.com","youtube.com"}}})
local c = require("htmlview.chrome")
assert(vim.fn.exists(":ChromeProfile") == 2 and vim.fn.exists(":ChromeBookmarks") == 2)
assert(vim.fn.exists(":ChromeSetup") == 2)
local notify, text = vim.notify
vim.notify = function(msg) text = msg end
vim.cmd("ChromeSetup")
vim.notify = notify
assert(text:find("chrome://extensions", 1, true) and text:find("browser[/\\]extension"))
assert(c.routes("https://www.youtube.com/watch?v=abc&list=123"))
assert(c.routes("google.com") and c.routes("https://maps.google.com:443/"))
for _, url in ipairs({"https://google.com.example.org", "https://notgoogle.com", "https://user@google.com",
  "javascript:alert(1)", "file:///google.com", "https://example.com/?url=google.com"}) do
  assert(not c.routes(url), "incorrect route for " .. url)
end

local tmp = vim.fn.tempname()
local root = tmp .. "/Google/Chrome/User Data/"
vim.env.LOCALAPPDATA = tmp
vim.fn.mkdir(root .. "Default", "p")
vim.fn.mkdir(root .. "Profile 2", "p")
local function write(path, obj)
  assert(vim.fn.writefile({vim.json.encode(obj)}, root .. path) == 0)
end
write("Local State", {profile={last_used="Profile 2", info_cache={
  Default={name="one"}, ["Profile 2"]={name="two"}, ["../"]={name="invalid"},
}}})
local function node(url) return {type="url",url=url,name="Example"} end
local function tree(items) return {roots={bookmark_bar={name="Bar",children=items}}} end
write("Default/Bookmarks", tree({node("https://example.org/"),node("javascript:void(0)")}))
write("Profile 2/AccountBookmarks", tree({{name="视频",children={node("https://youtube.com/")}}}))
local p, current = c.profiles()
assert(#p==2 and p[1].dir=="Profile 2" and current==p[1].dir)
local first = c.bookmarks()
assert(#first==2 and first[1].path=="Bar / 视频" and first[1].profile=="Profile 2")
write("Default/Bookmarks", tree({node("https://example.org/"),node("https://example.net/")}))
assert(#c.bookmarks()==3, "bookmark changes were not reloaded")
local got
vim.ui.select=function(items,opts,done)
  assert(opts.format_item(items[1]):find("Profile 2",1,true))
  done(items[1])
end
c.open=function(raw, profile, external) got={raw,profile,external} end
vim.cmd("ChromeBookmarks")
assert(vim.wait(1000,function()return got~=nil end))
assert(got[1]=="https://youtube.com/" and got[2]=="Profile 2")
vim.cmd("Chrome! https://example.org/path?arg=x&arg2=y")
assert(got[3] and got[1]=="https://example.org/path?arg=x&arg2=y")
vim.fn.delete(tmp,"rf")
print("PASS: Chrome profile selection, routing and read-only bookmarks")
