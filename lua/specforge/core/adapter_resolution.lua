local contracts = require("specforge.adapters.contracts")

local M = {}

---Resolve the configured or detected language, framework, and generator adapters.
---@param ctx SpecforgeContext Buffer and project context to inspect.
---@return SpecforgeLanguageAdapter|nil, SpecforgeFrameworkAdapter|nil, SpecforgeGeneratorAdapter|nil, string|nil
function M.resolve(ctx)
	if ctx.project and ctx.project.config_error then
		return nil, nil, nil, ctx.project.config_error
	end
	local cfg = ctx.project.config or {}
	local registered = contracts.list_registered()

	local lang_name = cfg.language
	---@type SpecforgeLanguageAdapter?
	local lang_adapter
	if lang_name then
		lang_adapter = contracts.get_language(lang_name)
	else
		for _, name in ipairs(registered.languages) do
			local candidate = contracts.get_language(name)
			if candidate and candidate.supports(ctx) then
				lang_adapter = candidate
				break
			end
		end
	end
	if not lang_adapter then
		return nil, nil, nil, "No matching language adapter found for current buffer/project"
	end

	local fw_name = cfg.framework
	local fw_adapter
	if fw_name then
		fw_adapter = contracts.get_framework(fw_name)
	else
		for _, name in ipairs(registered.frameworks) do
			local candidate = contracts.get_framework(name)
			if candidate and candidate.language == lang_adapter.name and candidate.supports(ctx, ctx.project) then
				fw_adapter = candidate
				break
			end
		end
	end
	if not fw_adapter then
		return nil, nil, nil, "No matching framework adapter found for language '" .. lang_adapter.name .. "'"
	end
	if fw_adapter.language ~= lang_adapter.name then
		return nil,
			nil,
			nil,
			"Framework '"
				.. fw_adapter.name
				.. "' supports language '"
				.. fw_adapter.language
				.. "', not '"
				.. lang_adapter.name
				.. "'"
	end

	local gen_name = cfg.generator
	local gen_adapter
	if gen_name then
		gen_adapter = contracts.get_generator(gen_name)
	else
		for _, name in ipairs(registered.generators) do
			local candidate = contracts.get_generator(name)
			if candidate and vim.tbl_contains(candidate.languages, lang_adapter.name) then
				gen_adapter = candidate
				break
			end
		end
	end
	if not gen_adapter then
		return nil, nil, nil, "No matching generator adapter found for language '" .. lang_adapter.name .. "'"
	end
	if not vim.tbl_contains(gen_adapter.languages, lang_adapter.name) then
		return nil,
			nil,
			nil,
			"Generator '" .. gen_adapter.name .. "' does not support language '" .. lang_adapter.name .. "'"
	end
	if not vim.tbl_contains(gen_adapter.frameworks, fw_adapter.name) then
		return nil,
			nil,
			nil,
			"Generator '" .. gen_adapter.name .. "' does not support framework '" .. fw_adapter.name .. "'"
	end

	return lang_adapter, fw_adapter, gen_adapter, nil
end

return M
