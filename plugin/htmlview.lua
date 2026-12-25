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

vim.api.nvim_create_user_command("Browser", function(opts)
  require("htmlview.browser").open(opts.args, opts.bang)
end, {
  nargs = "?",
  bang = true,
  -- The built-in file completer expands '?' in URL query strings as a glob.
  complete = function(lead)
    if lead:match("^%a+://") then return {} end
    return vim.fn.getcompletion(lead, "file")
  end,
  desc = "Open a WebView2 browser in a right split (Windows WezTerm)",
})

vim.api.nvim_create_user_command("Chrome", function(opts)
  require("htmlview.chrome").current(opts.args, opts.bang)
end, { nargs = "?", bang = true, desc = "Project Chrome in the split (! external Chrome)" })

vim.api.nvim_create_user_command("ChromeSetup", function(opts)
  require("htmlview.chrome").setup_info(opts.bang)
end, { bang = true, desc = "Show Chrome extension setup (! copies its folder path)" })

vim.api.nvim_create_user_command("ChromeProfile", function()
  require("htmlview.chrome").select_profile()
end, { desc = "Choose the Chrome profile for this Neovim session" })

vim.api.nvim_create_user_command("ChromeBookmarks", function(opts)
  require("htmlview.chrome").pick(opts.bang)
end, { bang = true, desc = "Browse Chrome bookmarks (! always opens in the source Chrome profile)" })
