-- Only set `opts` here: a `config` function would replace LazyVim's, which
-- registers the LSP keymaps (gd, gD, gr, ...).
return {
  "neovim/nvim-lspconfig",
  opts = function(_, opts)
    local servers = {
      "lua_ls",
      "nil_ls",
      "pyright",
      -- rust_analyzer is managed by rustaceanvim (lang.rust extra)
      "kotlin_language_server",
      "nim_langserver",
      "julials",
      "biome",
      "jsonls",
      "html",
      "cssls",
      "clangd",
    }

    for _, server in ipairs(servers) do
      -- mason = false: use the binaries on PATH, not Mason downloads
      opts.servers[server] = vim.tbl_deep_extend("force", opts.servers[server] or {}, { mason = false })
    end
  end,
}
