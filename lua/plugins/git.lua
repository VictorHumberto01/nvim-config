-- Source Control no estilo do VSCode:
--   diffview: painel lateral com "Changes"/"Staged Changes" e diff lado a lado
--   neogit:   tela de status/commit/push (abre o diffview para ver diffs)
return {
  {
    "sindrets/diffview.nvim",
    cmd = { "DiffviewOpen", "DiffviewClose", "DiffviewToggleFiles", "DiffviewFocusFiles", "DiffviewFileHistory" },
    keys = {
      {
        "<leader>gv",
        function()
          if next(require("diffview.lib").views) == nil then
            vim.cmd("DiffviewOpen")
          else
            vim.cmd("DiffviewClose")
          end
        end,
        desc = "Source Control (Diffview)",
      },
      { "<leader>gF", "<cmd>DiffviewFileHistory %<cr>", desc = "Histórico do arquivo (Diffview)" },
      { "<leader>gH", "<cmd>DiffviewFileHistory<cr>", desc = "Histórico do repo (Diffview)" },
    },
    opts = {
      enhanced_diff_hl = true,
      view = {
        merge_tool = { layout = "diff3_mixed" },
      },
      file_panel = {
        listing_style = "tree",
        win_config = { position = "left", width = 35 },
      },
      keymaps = {
        view = {
          { "n", "q", "<cmd>DiffviewClose<cr>", { desc = "Fechar Diffview" } },
        },
        file_panel = {
          { "n", "q", "<cmd>DiffviewClose<cr>", { desc = "Fechar Diffview" } },
          {
            "n",
            "cc",
            function()
              require("neogit").open({ "commit" })
            end,
            { desc = "Commit (Neogit)" },
          },
        },
      },
    },
  },
  {
    "NeogitOrg/neogit",
    cmd = "Neogit",
    dependencies = { "nvim-lua/plenary.nvim", "sindrets/diffview.nvim" },
    keys = {
      { "<leader>gn", "<cmd>Neogit<cr>", desc = "Neogit (status/commit)" },
      { "<leader>gC", "<cmd>Neogit commit<cr>", desc = "Commit (Neogit)" },
    },
    opts = {
      kind = "tab",
      integrations = { diffview = true, snacks = true },
    },
  },
}
