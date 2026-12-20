---Reusable integration checks for language, framework, and generator adapters.
local contracts = require("specforge.adapters.contracts")
local project = require("specforge.project")
local discovery = require("specforge.core.discovery")
local inference = require("specforge.core.inference")
local common = require("specforge.adapters.common")

local M = {}

local function fail(message)
	error("Specforge adapter suite: " .. message, 2)
end

local function expect(ok, message)
	if not ok then
		fail(message)
	end
end

---@generic T
---@param value T|nil
---@param message string
---@return T
local function require_value(value, message)
	if value == nil then
		fail(message)
	end
	return value
end

local function route_key(route)
	return table.concat({ route.method or "", route.path or "", route.handler_name or "" }, " ")
end

---Run reusable contract and integration checks against a fixture project.
---The fixture must contain `.specforge.json` selecting registered adapters.
---@param opts { project_root: string, expected_routes?: SpecforgeRouteInfo[], expected_types?: string[], timeout_ms?: integer, resolve_handler?: fun(route: SpecforgeRouteInfo, candidates: SpecforgeFunctionInfo[]): SpecforgeFunctionInfo }
---@return { project: SpecforgeProject, routes: SpecforgeRouteInfo[], endpoints: SpecforgeEndpoint[], checked_handlers: integer }
local function run_suite(opts)
	if type(opts) ~= "table" or type(opts.project_root) ~= "string" or opts.project_root == "" then
		fail("project_root must be a non-empty directory path")
	end
	local proj = project.detect(opts.project_root)
	expect(proj.config_source ~= nil, "fixture project must have a readable .specforge.json")
	expect(proj.config_error == nil, "fixture config failed to load: " .. tostring(proj.config_error))

	local lang = require_value(
		contracts.get_language(proj.config.language),
		"configured language adapter is not registered: " .. tostring(proj.config.language)
	)
	local framework = require_value(
		contracts.get_framework(proj.config.framework),
		"configured framework adapter is not registered: " .. tostring(proj.config.framework)
	)
	local generator = require_value(
		contracts.get_generator(proj.config.generator),
		"configured generator adapter is not registered: " .. tostring(proj.config.generator)
	)

	local checks = { { "language", lang }, { "framework", framework }, { "generator", generator } }
	for _, item in ipairs(checks) do
		local valid, contract_err = contracts.validate(item[1], item[2])
		expect(valid, item[1] .. " contract failed: " .. tostring(contract_err))
	end
	expect(framework.language == lang.name, "framework language does not match configured language")
	expect(vim.tbl_contains(generator.languages, lang.name), "generator does not support configured language")
	expect(vim.tbl_contains(generator.frameworks, framework.name), "generator does not support configured framework")

	for _, type_name in ipairs(opts.expected_types or {}) do
		local info = lang.get_type_info(proj.root, type_name)
		expect(info ~= nil, "get_type_info could not resolve expected type " .. type_name)
	end

	local routes, route_err
	if framework.capabilities.route_discovery then
		routes, route_err = framework.discover_routes(proj, common, lang)
		expect(route_err == nil, "project route discovery failed: " .. tostring(route_err))
		routes = require_value(routes, "discover_routes must return a route list")
	else
		expect(type(opts.expected_routes) ~= "table", "expected_routes requires route_discovery capability")
		routes = {}
	end

	local expected = opts.expected_routes
	if expected then
		local actual_by_key = {}
		for _, route in ipairs(routes) do
			actual_by_key[route_key(route)] = (actual_by_key[route_key(route)] or 0) + 1
		end
		expect(#routes == #expected, string.format("expected %d routes, discovered %d", #expected, #routes))
		for _, route in ipairs(expected) do
			local key = route_key(route)
			expect(actual_by_key[key] and actual_by_key[key] > 0, "missing expected route: " .. key)
			actual_by_key[key] = actual_by_key[key] - 1
		end
	end

	local functions = lang.list_functions(proj.root)
	expect(type(functions) == "table", "list_functions must return a function list")
	local function_by_name = {}
	for _, fn in ipairs(functions) do
		function_by_name[fn.name] = function_by_name[fn.name] or {}
		function_by_name[fn.name][#function_by_name[fn.name] + 1] = fn
	end

	local endpoints =
		require_value(discovery.discover_all(proj, lang, framework, generator), "core project discovery failed")
	local checked_handlers = 0
	for _, route in ipairs(routes) do
		local candidates = require_value(
			function_by_name[route.handler_name],
			"no local function found for route handler " .. tostring(route.handler_name)
		)
		expect(#candidates > 0, "no local function found for route handler " .. tostring(route.handler_name))
		local fn = opts.resolve_handler and opts.resolve_handler(route, candidates) or candidates[1]
		fn = require_value(fn, "could not resolve route handler " .. route.handler_name)
		local source, source_err = common.source.open_source(fn.file)
		local src = require_value(source, "unable to open handler source: " .. tostring(source_err))
		local ctx = {
			file = fn.file,
			filetype = vim.filetype.match({ filename = fn.file }) or "",
			lines = src.lines,
			cursor = { line = fn.start_line, col = 0 },
			project = proj,
		}
		expect(lang.supports(ctx) == true, "language adapter does not support fixture source " .. fn.file)
		expect(framework.supports(ctx, proj) == true, "framework adapter does not support fixture project")
		local current_fn, function_err = lang.get_current_function(ctx)
		current_fn = require_value(current_fn, "get_current_function failed: " .. tostring(function_err))
		expect(current_fn.name == fn.name, "get_current_function returned a different declaration")
		local analysis = framework.analyze_handler(fn, proj, lang)
		expect(type(analysis) == "table", "analyze_handler returned no result for " .. fn.name)
		expect(analysis.is_handler == true, "route handler was not classified as a handler: " .. fn.name)

		local callback_done, current_routes, current_err = false, nil, nil
		local lookup_ok, lookup_err = pcall(framework.get_current_route, fn, proj, common, function(found, err)
			callback_done, current_routes, current_err = true, found, err
		end)
		expect(lookup_ok, "get_current_route threw: " .. tostring(lookup_err))
		if not callback_done then
			vim.wait(opts.timeout_ms or 5000, function()
				return callback_done
			end, 10)
		end
		expect(callback_done, "get_current_route timed out for " .. fn.name)
		expect(current_err == nil, "current route lookup failed for " .. fn.name .. ": " .. tostring(current_err))
		current_routes = require_value(current_routes, "get_current_route must callback with a route list")
		local current_has_route = false
		for _, current in ipairs(current_routes) do
			if route_key(current) == route_key(route) then
				current_has_route = true
			end
		end
		expect(current_has_route, "current-route lookup missed project route " .. route_key(route))

		local ep = inference.build_endpoint({
			fn_info = fn,
			route = route,
			project = proj,
			lang_adapter = lang,
			fw_adapter = framework,
			gen_adapter = generator,
			mode = "validate",
		})
		local lines = generator.generate(ep, proj.config)
		expect(type(lines) == "table" and #lines > 0, "generator returned no documentation for " .. fn.name)
		expect(generator.parse_existing(lines) ~= nil, "generator cannot parse its own output for " .. fn.name)
		local diagnostics = generator.validate(ep, lines, lang, proj)
		expect(type(diagnostics) == "table", "generator validation must return diagnostics for " .. fn.name)
		checked_handlers = checked_handlers + 1
	end
	return { project = proj, routes = routes, endpoints = endpoints, checked_handlers = checked_handlers }
end

---Run the fixture suite and clean up buffers opened during its checks.
---@param opts { project_root: string, expected_routes?: SpecforgeRouteInfo[], expected_types?: string[], timeout_ms?: integer, resolve_handler?: fun(route: SpecforgeRouteInfo, candidates: SpecforgeFunctionInfo[]): SpecforgeFunctionInfo }
---@return { project: SpecforgeProject, routes: SpecforgeRouteInfo[], endpoints: SpecforgeEndpoint[], checked_handlers: integer }
function M.run(opts)
	local initial_buffers = common.source.loaded_buffers()
	local ok, result = xpcall(function()
		return run_suite(opts)
	end, debug.traceback)
	for path, bufnr in pairs(common.source.loaded_buffers()) do
		if not initial_buffers[path] and vim.api.nvim_buf_is_valid(bufnr) then
			vim.api.nvim_buf_delete(bufnr, { force = true })
		end
	end
	if not ok then
		error(result, 0)
	end
	return result
end

return M
