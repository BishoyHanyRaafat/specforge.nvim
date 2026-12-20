local config = require("specforge.config")
local commands = require("specforge.commands")
local contracts = require("specforge.adapters.contracts")
local context = require("specforge.context")
local adapter_resolution = require("specforge.core.adapter_resolution")

local M = {}

local adapters_loaded = false
local SCHEMA_URL =
	"https://raw.githubusercontent.com/BishoyHanyRaafat/specforge.nvim/main/schemas/specforge.schema.json"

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

---Configure Specforge user options, adapters, commands, and keymaps.
---@param opts? SpecforgeSetupOptions Partial setup configuration.
function M.setup(opts)
	config.setup(opts)
	M.ensure_adapters()
	commands.register()
	commands.register_keymaps(config.get_user_config())
end

---Create a project .specforge.json using detected adapters and the published schema.
---@return string|nil filepath
---@return string|nil err
function M.init_project()
	local adapters_ok, adapters_err = pcall(M.ensure_adapters)
	if not adapters_ok then
		local message = "Unable to register adapters: " .. tostring(adapters_err)
		vim.notify("specforge: " .. message, vim.log.levels.ERROR)
		return nil, message
	end

	local context_ok, ctx = pcall(context.from_buffer)
	if not context_ok then
		local message = "Unable to inspect the current project: " .. tostring(ctx)
		vim.notify("specforge: " .. message, vim.log.levels.ERROR)
		return nil, message
	end

	local config_path = ctx.project.root .. "/.specforge.json"
	if vim.fn.filereadable(config_path) == 1 then
		local message = ".specforge.json already exists at " .. config_path
		vim.notify("specforge: " .. message, vim.log.levels.WARN)
		return nil, message
	end

	local resolve_ok, language, framework, generator, resolve_err = pcall(adapter_resolution.resolve, ctx)
	if not resolve_ok then
		resolve_err = language
		language, framework, generator = nil, nil, nil
	end
	if resolve_err or not language or not framework or not generator then
		local message = "Unable to detect a compatible language, framework, and generator: "
			.. tostring(resolve_err or "no matching adapter was found")
		vim.notify("specforge: " .. message, vim.log.levels.WARN)
		return nil, message
	end

	local encode_ok, config_lines = pcall(function()
		return {
			"{",
			'  "$schema": ' .. vim.json.encode(SCHEMA_URL) .. ",",
			'  "language": ' .. vim.json.encode(language.name) .. ",",
			'  "framework": ' .. vim.json.encode(framework.name) .. ",",
			'  "generator": ' .. vim.json.encode(generator.name),
			"}",
		}
	end)
	if not encode_ok then
		local message = "Unable to encode .specforge.json: " .. tostring(config_lines)
		vim.notify("specforge: " .. message, vim.log.levels.ERROR)
		return nil, message
	end
	local write_ok, write_result = pcall(vim.fn.writefile, config_lines, config_path)
	if not write_ok or write_result ~= 0 then
		local message = "Unable to write .specforge.json: " .. tostring(write_result)
		vim.notify("specforge: " .. message, vim.log.levels.ERROR)
		return nil, message
	end

	vim.notify("Created " .. config_path, vim.log.levels.INFO)
	return config_path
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
