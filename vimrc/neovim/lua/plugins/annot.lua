return {
  dir = vim.fn.stdpath("config") .. "/local/annot.nvim",
  name = "annot",
  event = { "BufReadPost", "BufNewFile" },
  cmd = "Annot",
  keys = {
    { "<leader>aa", "<cmd>Annot add<cr>", desc = "Annot: add/edit" },
    { "<leader>aa", ":Annot add<cr>", mode = "x", desc = "Annot: add/edit range" },
    { "<leader>ad", "<cmd>Annot del<cr>", desc = "Annot: delete" },
    { "<leader>as", "<cmd>Annot send<cr>", desc = "Annot: send" },
    { "<leader>at", "<cmd>Annot toggle<cr>", desc = "Annot: toggle" },
    { "<leader>ab", "<cmd>Annot show<cr>", desc = "Annot: show" },
    { "<leader>al", "<cmd>Annot list<cr>", desc = "Annot: list" },
    { "<leader>aL", "<cmd>Annot list all<cr>", desc = "Annot: list all" },
  },
  opts = {},
}
