local config = require("specforge.config")
local commands = require("specforge.commands")
local contracts = require("specforge.adapters.contracts")
local context = require("specforge.context")

local M = {}

local adapters_loaded = false

function M.ensure_adapters()
	if adapters_loaded then
		return
	end
	adapters_loaded = true
	contracts.register_language(require("specforge.adapters.languages.go"))
	contracts.register_language(require("specforge.adapters.languages.rust"))
	contracts.register_framework(require("specforge.adapters.frameworks.gin"))
	contracts.register_framework(require("specforge.adapters.frameworks.axum"))
	contracts.register_generator(require("specforge.adapters.generators.swaggo"))
	contracts.register_generator(require("specforge.adapters.generators.utoipa"))
end

---@param opts? table
function M.setup(opts)
	config.setup(opts)
	M.ensure_adapters()
	commands.register()
	commands.register_keymaps(config.get_user_config())
end

---@param opts? table
function M.generate(opts)
	M.ensure_adapters()
	return require("specforge.core.engine").generate_current(opts)
end

---@param opts? table
function M.update(opts)
	M.ensure_adapters()
	return require("specforge.core.engine").update_current(opts)
end

---@param opts? table
function M.validate(opts)
	M.ensure_adapters()
	return require("specforge.core.engine").validate_current(opts)
end

---@param opts? table
function M.discover(opts)
	M.ensure_adapters()
	return require("specforge.core.engine").discover_project(opts)
end

function M.show_config()
	M.ensure_adapters()
	local ctx = context.from_buffer()
	local lines = {
		"Specforge Resolved Configuration",
		"Project Root: " .. ctx.project.root,
		"Config Source: " .. tostring(ctx.project.config_source or "defaults/user"),
		"",
	}
	for _, line in ipairs(vim.split(vim.inspect(ctx.project.config), "\n")) do
		table.insert(lines, line)
	end
	require("specforge.ui.preview").show_text("Specforge Config", lines, ctx.project.config.ui)
end

return M
