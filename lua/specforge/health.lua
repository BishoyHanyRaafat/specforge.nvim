---Neovim health report for Specforge and its registered adapters.
local M = {}

local function report_adapter_group(kind, names, contracts)
	if #names == 0 then
		vim.health.error("No " .. kind .. " adapters are registered")
		return
	end
	table.sort(names)
	for _, name in ipairs(names) do
		local getter = contracts["get_" .. kind]
		local adapter = getter(name)
		local valid, err = contracts.validate(kind, adapter)
		if valid then
			vim.health.ok(string.format("%s adapter '%s' is registered and valid", kind, name))
		else
			vim.health.error(string.format("%s adapter '%s' is invalid: %s", kind, name, tostring(err)))
		end
	end
end

local function check_config()
	local project = require("specforge.project").detect()
	if project.config_error then
		vim.health.error(project.config_error)
	elseif project.config_source then
		vim.health.ok("Project config loaded from " .. project.config_source)
		local lang = project.config.language
		local framework = project.config.framework
		local generator = project.config.generator
		local contracts = require("specforge.adapters.contracts")
		if lang and not contracts.get_language(lang) then
			vim.health.error(".specforge.json selects unregistered language adapter '" .. lang .. "'")
		end
		if framework and not contracts.get_framework(framework) then
			vim.health.error(".specforge.json selects unregistered framework adapter '" .. framework .. "'")
		end
		if generator and not contracts.get_generator(generator) then
			vim.health.error(".specforge.json selects unregistered generator adapter '" .. generator .. "'")
		end
		local language_adapter = lang and contracts.get_language(lang)
		local framework_adapter = framework and contracts.get_framework(framework)
		local generator_adapter = generator and contracts.get_generator(generator)
		if language_adapter and framework_adapter and framework_adapter.language ~= language_adapter.name then
			vim.health.error(
				string.format(
					"Framework '%s' requires language '%s', config selects '%s'",
					framework,
					framework_adapter.language,
					lang
				)
			)
		end
		if
			generator_adapter
			and language_adapter
			and not vim.tbl_contains(generator_adapter.languages, language_adapter.name)
		then
			vim.health.error(string.format("Generator '%s' does not support language '%s'", generator, lang))
		end
		if
			generator_adapter
			and framework_adapter
			and not vim.tbl_contains(generator_adapter.frameworks, framework_adapter.name)
		then
			vim.health.error(string.format("Generator '%s' does not support framework '%s'", generator, framework))
		end
	else
		vim.health.info("No .specforge.json found for the current project; using defaults and setup options")
	end
end

local function check_treesitter(languages)
	local ts = require("specforge.adapters.common").ts
	for _, language in ipairs(languages) do
		local ok, root, err = pcall(ts.parse, { file = "", lines = {}, ts_source = "" }, language)
		if ok and root then
			vim.health.ok("Tree-sitter parser available for '" .. language .. "'")
		else
			vim.health.error(
				string.format("Tree-sitter parser unavailable for '%s': %s", language, tostring(ok and err or root))
			)
		end
	end
end

---Report plugin version, adapter, parser, config, and optional LSP status.
---@return nil
function M.check()
	vim.health.start("Specforge")
	if vim.fn.has("nvim-0.10") == 1 then
		vim.health.ok("Neovim 0.10 or newer is available")
	else
		vim.health.error("Specforge requires Neovim 0.10 or newer")
	end

	local ok, specforge = pcall(require, "specforge")
	if not ok then
		vim.health.error("Unable to load Specforge: " .. tostring(specforge))
		return
	end
	local registered, err = pcall(specforge.ensure_adapters)
	if not registered then
		vim.health.error("Built-in adapter registration failed: " .. tostring(err))
		return
	end

	local contracts = require("specforge.adapters.contracts")
	local adapters = contracts.list_registered()
	vim.health.start("Adapters")
	report_adapter_group("language", adapters.languages, contracts)
	report_adapter_group("framework", adapters.frameworks, contracts)
	report_adapter_group("generator", adapters.generators, contracts)

	local language_names = {}
	for _, name in ipairs(adapters.languages) do
		local adapter = contracts.get_language(name)
		if adapter and adapter.name == "go" then
			language_names[#language_names + 1] = name
		end
	end
	if #language_names > 0 then
		vim.health.start("Tree-sitter")
		check_treesitter(language_names)
	end

	vim.health.start("Project configuration")
	local config_ok, config_err = pcall(check_config)
	if not config_ok then
		vim.health.error("Unable to inspect project config: " .. tostring(config_err))
	end

	vim.health.start("LSP")
	local clients = vim.lsp.get_clients({ bufnr = 0, name = "gopls" })
	if #clients > 0 then
		vim.health.ok("gopls is attached; Gin current-route lookup can use LSP references")
	else
		vim.health.info("gopls is not attached; local Gin route scanning remains available")
	end
end

return M
