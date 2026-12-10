-- Keymaps are automatically loaded on the VeryLazy event
-- Default keymaps that are always set: https://github.com/LazyVim/LazyVim/blob/main/lua/lazyvim/config/keymaps.lua
-- Add any additional keymaps here

-- Toggle a terminal in the current file's directory (falls back to cwd)
vim.keymap.set("n", "<leader>t", function()
  local dir = vim.fn.expand("%:p:h")
  if dir == "" or vim.fn.isdirectory(dir) == 0 then
    dir = vim.uv.cwd()
  end
  Snacks.terminal.toggle(nil, { cwd = dir })
end, { desc = "Terminal (current dir)" })
