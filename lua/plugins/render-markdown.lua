return {
  "MeanderingProgrammer/render-markdown.nvim",
  dependencies = { "nvim-treesitter/nvim-treesitter", "nvim-mini/mini.icons" },
  ---@module 'render-markdown'
  ---@type render.md.UserConfig
  opts = {
    -- Aproxima a aparência do editor do Obsidian.
    preset = "obsidian",
    enabled = true,
    yaml = {
      enabled = true,
    },
    heading = {
      enabled = true,
    },
  },
  keys = {
    {
      "<leader>mp",
      "<cmd>RenderMarkdown preview<cr>",
      ft = { "markdown" },
      desc = "Markdown Preview Split (dentro do Vim)",
    },
  },
}
