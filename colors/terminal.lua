-- Use the terminal emulator's ANSI palette instead of a Neovim colorscheme.
vim.o.termguicolors = false
vim.cmd("highlight clear")
vim.cmd("syntax reset")
vim.g.colors_name = "terminal"
