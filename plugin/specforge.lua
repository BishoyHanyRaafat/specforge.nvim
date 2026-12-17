if vim.g.loaded_specforge == 1 then
  return
end
vim.g.loaded_specforge = 1

require("specforge.commands").register()
