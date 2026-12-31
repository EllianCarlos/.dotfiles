-- Render markdown in-buffer, keeping the fence's language and info string
-- (e.g. ```lua init.lua) visible as a header on each code block.
return {
  {
    "MeanderingProgrammer/render-markdown.nvim",
    ft = { "markdown" },
    dependencies = { "nvim-treesitter/nvim-treesitter", "nvim-mini/mini.icons" },
    opts = {
      code = {
        sign = false,
        language_icon = true,
        language_name = true,
        language_info = true,
        border = "thin",
      },
    },
  },
}
