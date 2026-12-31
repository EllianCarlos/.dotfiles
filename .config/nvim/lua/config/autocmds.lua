-- Autocmds are automatically loaded on the VeryLazy event
-- Default autocmds that are always set: https://github.com/LazyVim/LazyVim/blob/main/lua/lazyvim/config/autocmds.lua
-- Add any additional autocmds here

-- LazyVim's core wrap_spell group covers "plaintex" but not "tex" (the
-- filetype vimtex actually assigns to real LaTeX documents), so mirror it here.
vim.api.nvim_create_autocmd("FileType", {
  group = vim.api.nvim_create_augroup("tex_wrap_spell", { clear = true }),
  pattern = { "tex" },
  callback = function()
    vim.opt_local.wrap = true
    vim.opt_local.spell = true
  end,
})

-- Mail composed in neomutt: LazyVim's formatexpr overrides gq and does not
-- wrap plain text, so clear it and wrap at 72 columns, as kernel lists expect.
vim.api.nvim_create_autocmd("FileType", {
  group = vim.api.nvim_create_augroup("mail_wrap", { clear = true }),
  pattern = { "mail" },
  callback = function()
    vim.opt_local.formatexpr = ""
    vim.opt_local.textwidth = 72
    vim.opt_local.formatoptions:append("t")
  end,
})

-- LaTeX: latexindent takes 0.3-1 s, so format after the write, not before it.
-- b:autoformat = false turns off LazyVim's blocking format-on-save here;
-- the global toggle (vim.g.autoformat) still applies.
local tex_format = vim.api.nvim_create_augroup("tex_format_after_save", { clear = true })
vim.api.nvim_create_autocmd("FileType", {
  group = tex_format,
  pattern = { "tex" },
  callback = function()
    vim.b.autoformat = false
  end,
})
vim.api.nvim_create_autocmd("BufWritePost", {
  group = tex_format,
  callback = function(ev)
    local buf = ev.buf
    if vim.bo[buf].filetype ~= "tex" or vim.g.autoformat == false or vim.b[buf].tex_format_writing then
      return
    end
    -- conform drops the result if the buffer changes while it is running
    require("conform").format({ bufnr = buf, async = true, lsp_format = "never" }, function(err)
      if err or not vim.api.nvim_buf_is_valid(buf) or not vim.bo[buf].modified then
        return
      end
      vim.b[buf].tex_format_writing = true
      pcall(vim.api.nvim_buf_call, buf, function()
        vim.cmd("silent update")
      end)
      vim.b[buf].tex_format_writing = false
    end)
  end,
})
