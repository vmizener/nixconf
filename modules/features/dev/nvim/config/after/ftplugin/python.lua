local utils = require("utils")

-- Autoformat on write
vim.api.nvim_create_augroup("PythonConfig", {})
vim.api.nvim_create_autocmd("BufWritePre", {
  pattern = "*.py",
  callback = function()
    utils.reformat()
  end,
  group = "PythonConfig",
})
