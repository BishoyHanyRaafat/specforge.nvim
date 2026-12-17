local M = {}

local registered = false

function M.register()
  if registered then
    return
  end
  registered = true

  vim.api.nvim_create_user_command("SpecforgeGenerate", function()
    require("specforge").generate()
  end, { desc = "Generate API documentation for the current handler" })

  vim.api.nvim_create_user_command("SpecforgeUpdate", function()
    require("specforge").update()
  end, { desc = "Update existing API documentation for the current handler" })

  vim.api.nvim_create_user_command("SpecforgeValidate", function()
    require("specforge").validate()
  end, { desc = "Validate API documentation for the current handler" })

  vim.api.nvim_create_user_command("SpecforgeDiscover", function()
    require("specforge").discover()
  end, { desc = "Discover API endpoints in the current project" })

  vim.api.nvim_create_user_command("SpecforgeConfig", function()
    require("specforge").show_config()
  end, { desc = "Inspect resolved specforge configuration" })
end

---@param cfg SpecforgeConfig
function M.register_keymaps(cfg)
  if not cfg or not cfg.keymaps or not cfg.keymaps.enabled then
    return
  end
  local km = cfg.keymaps
  if km.generate then
    vim.keymap.set("n", km.generate, "<cmd>SpecforgeGenerate<CR>", { desc = "Specforge: Generate docs" })
  end
  if km.update then
    vim.keymap.set("n", km.update, "<cmd>SpecforgeUpdate<CR>", { desc = "Specforge: Update docs" })
  end
  if km.validate then
    vim.keymap.set("n", km.validate, "<cmd>SpecforgeValidate<CR>", { desc = "Specforge: Validate docs" })
  end
  if km.discover then
    vim.keymap.set("n", km.discover, "<cmd>SpecforgeDiscover<CR>", { desc = "Specforge: Discover endpoints" })
  end
end

return M
