local vault_path = vim.env.OBSIDIAN_VAULT or vim.fn.expand("~/Notas")

return {
  "hisbaan/dataview.nvim",
  enabled = vim.fn.isdirectory(vault_path) == 1,
  -- only load dataview.nvim for files in your obsidian vault
  event = {
    "BufEnter " .. vault_path .. "/**",
  },
  -- configuration here, see below for full configuration options
  opts = {
    vault_dir = vault_path,
    buffer_type = "float", -- float | split | vsplit | tab
  },
  keys = {
    {
      "<leader>dc",
      "<cmd>DataviewCompile<cr>",
      ft = "markdown",
      desc = "Compilar Dataview sob o cursor",
    },
  },
}
