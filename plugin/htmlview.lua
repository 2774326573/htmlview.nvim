if vim.g.loaded_htmlview == 1 then
  return
end
vim.g.loaded_htmlview = 1

vim.api.nvim_create_user_command("HtmlToMd", function(cmd_opts)
  require("htmlview").open(cmd_opts.args, { raw = cmd_opts.bang })
end, {
  nargs = "?",
  bang = true,
  complete = "file",
  desc = "Filter current HTML buffer, local HTML file, or web URL into Markdown preview (! keeps full body)",
})

vim.api.nvim_create_user_command("ImgView", function(cmd_opts)
  require("htmlview").open_image(cmd_opts.args)
end, {
  nargs = "?",
  complete = "file",
  desc = "Open local or remote image with system viewer (defaults to link under cursor)",
})

vim.api.nvim_create_user_command("WebSearch", function(cmd_opts)
  require("htmlview").search(cmd_opts.args)
end, {
  nargs = "*",
  desc = "Search the web (Google -> Bing fallback) and preview results as Markdown",
})

vim.api.nvim_create_user_command("HtmlCookieSet", function(cmd_opts)
  require("htmlview").cookie_set(cmd_opts.args)
end, {
  nargs = "?",
  desc = "Save local session cookies for a domain (Cookie header or cookies.txt path)",
})

vim.api.nvim_create_user_command("HtmlCookieList", function()
  require("htmlview").cookie_list()
end, {
  desc = "List domains with saved local session cookies",
})

vim.api.nvim_create_user_command("HtmlCookieClear", function(cmd_opts)
  require("htmlview").cookie_clear(cmd_opts.args)
end, {
  nargs = "?",
  desc = "Clear saved local session cookies for a domain (or all if omitted)",
})
