local contracts = require("specforge.adapters.contracts")
local context_mod = require("specforge.context")
local discovery = require("specforge.core.discovery")
local inference = require("specforge.core.inference")
local synchronization = require("specforge.core.synchronization")
local validation = require("specforge.core.validation")
local endpoint_mod = require("specforge.core.endpoint")
local preview_ui = require("specforge.ui.preview")
local common = require("specforge.adapters.common")

local M = {}

---@param ctx SpecforgeContext
---@return SpecforgeLanguageAdapter|nil, SpecforgeFrameworkAdapter|nil, SpecforgeGeneratorAdapter|nil, string|nil
local function resolve_adapters(ctx)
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

---@param mode "generate"|"update"
---@param opts? table
---@return { endpoint: SpecforgeEndpoint, lines: string[], applied: boolean }|nil
local function run_doc_flow(mode, opts)
	opts = opts or {}
	local context_ok, ctx = pcall(context_mod.from_buffer, opts)
	if not context_ok then
		vim.notify("specforge: Unable to read current buffer: " .. tostring(ctx), vim.log.levels.WARN)
		return nil
	end
	local lang_adapter, fw_adapter, gen_adapter, err = resolve_adapters(ctx)
	if err or not lang_adapter or not fw_adapter or not gen_adapter then
		vim.notify("specforge: " .. tostring(err), vim.log.levels.WARN)
		return nil
	end

	local fn_info = lang_adapter.get_current_function(ctx)
	if not fn_info then
		vim.notify("specforge: Cursor is not inside a function or handler", vim.log.levels.WARN)
		return nil
	end

	local result
	local changedtick = vim.api.nvim_buf_get_changedtick(ctx.bufnr)
	local completed = false
	local function complete(routes, route_err)
		if completed then
			return
		end
		completed = true
		if route_err then
			vim.notify("specforge: Route lookup failed: " .. tostring(route_err), vim.log.levels.WARN)
			if opts.on_complete then
				opts.on_complete(nil, route_err)
			end
			return
		end
		if not vim.api.nvim_buf_is_valid(ctx.bufnr) or vim.api.nvim_buf_get_changedtick(ctx.bufnr) ~= changedtick then
			local stale_err = "Buffer changed while route lookup was pending; run the command again"
			vim.notify("specforge: " .. stale_err, vim.log.levels.WARN)
			if opts.on_complete then
				opts.on_complete(nil, stale_err)
			end
			return
		end
		local route = discovery.match_route_to_handler(fn_info, routes or {})

		local ep = inference.build_endpoint({
			fn_info = fn_info,
			route = route,
			project = ctx.project,
			lang_adapter = lang_adapter,
			fw_adapter = fw_adapter,
			gen_adapter = gen_adapter,
			mode = mode,
		})

		local function render(target_ep)
			if mode == "update" and fn_info.existing_doc_lines then
				return gen_adapter.update(target_ep, fn_info.existing_doc_lines, ctx.project.config)
			end
			return gen_adapter.generate(target_ep, ctx.project.config)
		end

		local render_ok, doc_lines = pcall(render, ep)
		if not render_ok or type(doc_lines) ~= "table" then
			local generation_err = render_ok and "Generator returned invalid documentation" or tostring(doc_lines)
			vim.notify("specforge: Documentation generation failed: " .. generation_err, vim.log.levels.WARN)
			if opts.on_complete then
				opts.on_complete(nil, generation_err)
			end
			return
		end
		local confirm = opts.confirm
		if confirm == nil then
			confirm = ctx.project.config.ui and ctx.project.config.ui.confirm
		end

		if confirm then
			preview_ui.confirm_endpoint({
				endpoint = ep,
				render_fn = render,
				ui_config = ctx.project.config.ui,
				title = mode == "update" and "Specforge Update Preview" or "Specforge Generate Preview",
				on_confirm = function(_, final_lines)
					if
						not vim.api.nvim_buf_is_valid(ctx.bufnr)
						or vim.api.nvim_buf_get_changedtick(ctx.bufnr) ~= changedtick
					then
						vim.notify(
							"specforge: Buffer changed while preview was open; run the command again",
							vim.log.levels.WARN
						)
						return
					end
					local applied, apply_err = pcall(synchronization.apply_to_buffer, ctx.bufnr, fn_info, final_lines)
					if not applied then
						vim.notify(
							"specforge: Unable to apply documentation: " .. tostring(apply_err),
							vim.log.levels.WARN
						)
						return
					end
					vim.notify("specforge: Documentation applied for " .. fn_info.name, vim.log.levels.INFO)
				end,
			})
			result = { endpoint = ep, lines = doc_lines, applied = false }
			return
		end

		local applied, apply_err = pcall(synchronization.apply_to_buffer, ctx.bufnr, fn_info, doc_lines)
		if not applied then
			vim.notify("specforge: Unable to apply documentation: " .. tostring(apply_err), vim.log.levels.WARN)
			if opts.on_complete then
				opts.on_complete(nil, tostring(apply_err))
			end
			return
		end
		result = { endpoint = ep, lines = doc_lines, applied = true }
		if opts.on_complete then
			opts.on_complete(result)
		end
	end
	local ok, route_err = pcall(fw_adapter.get_current_route, fn_info, ctx.project, common, complete)
	if not ok then
		complete({}, "Framework route lookup failed: " .. tostring(route_err))
	end
	return result
end

---@param opts? table
function M.generate_current(opts)
	return run_doc_flow("generate", opts)
end

---@param opts? table
function M.update_current(opts)
	return run_doc_flow("update", opts)
end

---@param opts? table
---@return SpecforgeDiagnostic[]|nil
function M.validate_current(opts)
	opts = opts or {}
	local ctx_ok, ctx = pcall(context_mod.from_buffer, opts)
	if not ctx_ok then
		vim.notify("specforge: Unable to read current buffer: " .. tostring(ctx), vim.log.levels.WARN)
		return nil
	end
	local lang_adapter, fw_adapter, gen_adapter, err = resolve_adapters(ctx)
	if err or not lang_adapter or not fw_adapter or not gen_adapter then
		vim.notify("specforge: " .. tostring(err), vim.log.levels.WARN)
		return nil
	end

	local fn_info = lang_adapter.get_current_function(ctx)
	if not fn_info then
		vim.notify("specforge: Cursor is not inside a function or handler", vim.log.levels.WARN)
		return nil
	end

	local changedtick = vim.api.nvim_buf_get_changedtick(ctx.bufnr)
	local result
	local completed = false
	local function complete(routes, route_err)
		if completed then
			return
		end
		completed = true
		if route_err then
			vim.notify("specforge: Route lookup failed: " .. tostring(route_err), vim.log.levels.WARN)
			if opts.on_complete then
				opts.on_complete(nil, route_err)
			end
			return
		end
		if not vim.api.nvim_buf_is_valid(ctx.bufnr) or vim.api.nvim_buf_get_changedtick(ctx.bufnr) ~= changedtick then
			local stale_err = "Buffer changed while route lookup was pending; validation was canceled"
			vim.notify("specforge: " .. stale_err, vim.log.levels.WARN)
			if opts.on_complete then
				opts.on_complete(nil, stale_err)
			end
			return
		end
		local built, ep = pcall(inference.build_endpoint, {
			fn_info = fn_info,
			route = discovery.match_route_to_handler(fn_info, routes or {}),
			project = ctx.project,
			lang_adapter = lang_adapter,
			fw_adapter = fw_adapter,
			gen_adapter = gen_adapter,
			mode = "validate",
		})
		if not built then
			vim.notify("specforge: Endpoint inference failed: " .. tostring(ep), vim.log.levels.WARN)
			if opts.on_complete then
				opts.on_complete(nil, tostring(ep))
			end
			return
		end
		local valid, diags = pcall(validation.validate_handler, ep, fn_info, gen_adapter, lang_adapter, ctx.project)
		if not valid then
			vim.notify("specforge: Validation failed: " .. tostring(diags), vim.log.levels.WARN)
			if opts.on_complete then
				opts.on_complete(nil, tostring(diags))
			end
			return
		end
		if opts.publish_diagnostics ~= false then
			validation.publish_diagnostics(ctx.bufnr, diags)
		end
		if opts.silent ~= true then
			if #diags == 0 then
				vim.notify("specforge: Documentation for " .. fn_info.name .. " is valid", vim.log.levels.INFO)
			else
				local lines = { "Validation issues for " .. fn_info.name .. ":", "" }
				for _, d in ipairs(diags) do
					table.insert(lines, string.format("L%d [%s] %s", d.line or 1, d.code, d.message))
				end
				preview_ui.show_text("Specforge Validation", lines, ctx.project.config.ui)
			end
		end
		result = diags
		if opts.on_complete then
			opts.on_complete(diags)
		end
	end
	local route_ok, route_err = pcall(fw_adapter.get_current_route, fn_info, ctx.project, common, complete)
	if not route_ok then
		complete({}, "Framework route lookup failed: " .. tostring(route_err))
	end
	return result
end

---@param opts? table
---@return SpecforgeEndpoint[]|nil
function M.discover_project(opts)
	opts = opts or {}
	local ctx_ok, ctx = pcall(context_mod.from_buffer, opts)
	if not ctx_ok then
		vim.notify("specforge: Unable to read current buffer: " .. tostring(ctx), vim.log.levels.WARN)
		return nil
	end
	local lang_adapter, fw_adapter, gen_adapter, err = resolve_adapters(ctx)
	if err or not lang_adapter or not fw_adapter then
		vim.notify("specforge: " .. tostring(err), vim.log.levels.WARN)
		return nil
	end

	local endpoints, discovery_err = discovery.discover_all(ctx.project, lang_adapter, fw_adapter, gen_adapter)
	if not endpoints then
		vim.notify("specforge: " .. tostring(discovery_err), vim.log.levels.WARN)
		return nil
	end
	if opts.silent ~= true then
		local lines = {
			string.format("Discovered %d endpoint(s) in %s", #endpoints, ctx.project.root),
			string.rep("─", 60),
		}
		for _, ep in ipairs(endpoints) do
			local m = endpoint_mod.has_value(ep.method) and ep.method.value or "?"
			local p = endpoint_mod.has_value(ep.path) and ep.path.value or "?"
			local h = ep.id ~= "" and ep.id or ep.metadata.handler
			table.insert(lines, string.format("%-7s %-30s -> %s", m, p, h))
		end
		preview_ui.show_text("Specforge Endpoints", lines, ctx.project.config.ui)
	end

	return endpoints
end

return M
