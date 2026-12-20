local M = {}

local registered = false
local DEFAULT_KEYMAPS = {
	generate = "<leader>spg",
	update = "<leader>spu",
	validate = "<leader>spv",
	discover = "<leader>spd",
}

local function is_default_keymap_set(keymaps)
	for name, lhs in pairs(DEFAULT_KEYMAPS) do
		if keymaps[name] ~= lhs then
			return false
		end
	end
	return true
end

local function register_which_key_group()
	local ok, which_key = pcall(require, "which-key")
	if not ok then
		return
	end

	if type(which_key.add) == "function" then
		pcall(which_key.add, { { "<leader>sp", group = "Specforge" } })
	elseif type(which_key.register) == "function" then
		pcall(which_key.register, { sp = { name = "Specforge" } }, { prefix = "<leader>" })
	end
end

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

	vim.api.nvim_create_user_command("SpecforgeInit", function()
		require("specforge").init_project()
	end, { desc = "Create .specforge.json from detected adapters" })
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
	if is_default_keymap_set(km) then
		register_which_key_group()
	end
end

return M
