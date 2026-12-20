local endpoint_mod = require("specforge.core.endpoint")
local common = require("specforge.adapters.common")

local M = {}

---@param fn_info SpecforgeFunctionInfo
---@param route SpecforgeRouteInfo
---@return integer score
local function score_match(fn_info, route)
	if route.handler_name ~= fn_info.name then
		return 0
	end

	local score = 10
	local fn_recv = fn_info.receiver and fn_info.receiver:lower() or nil
	local r_hint = route.receiver_hint and route.receiver_hint:lower() or nil

	if not fn_recv and not r_hint then
		return score + 20
	end

	if fn_recv and r_hint then
		if fn_recv == r_hint then
			return score + 30
		end
		-- e.g. `postHandler` vs `PostHandler` or `handler` vs `Handler`
		if r_hint:find(fn_recv, 1, true) or fn_recv:find(r_hint, 1, true) then
			return score + 20
		end
		-- Single-letter receiver hint or `h` -> `Handler`
		if fn_recv:sub(1, 1) == r_hint:sub(1, 1) then
			return score + 5
		end
		-- Receiver exists on both sides; keep base match score so unique method names still link
		return score + 1
	end

	return score
end

---@param fn_info SpecforgeFunctionInfo
---@param routes SpecforgeRouteInfo[]
---@return SpecforgeRouteInfo|nil, SpecforgeRouteInfo[]
function M.match_route_to_handler(fn_info, routes)
	local matches = {}
	local best_route = nil
	local best_score = 0

	for _, route in ipairs(routes) do
		local s = score_match(fn_info, route)
		if s > 0 then
			table.insert(matches, route)
			if s > best_score then
				best_score = s
				best_route = route
			end
		end
	end

	return best_route, matches
end

---@param proj SpecforgeProject
---@param lang_adapter SpecforgeLanguageAdapter
---@param fw_adapter SpecforgeFrameworkAdapter
---@param gen_adapter SpecforgeGeneratorAdapter|nil
---@return table[]|nil endpoints
---@return string|nil err
function M.discover_all(proj, lang_adapter, fw_adapter, gen_adapter)
	if
		not fw_adapter.capabilities
		or not fw_adapter.capabilities.route_discovery
		or type(fw_adapter.discover_routes) ~= "function"
	then
		return nil, "Framework '" .. fw_adapter.name .. "' does not support project route discovery"
	end
	local ok, routes, route_err = pcall(fw_adapter.discover_routes, proj, common, lang_adapter)
	if not ok then
		return nil, "Route discovery failed: " .. tostring(routes)
	end
	if route_err then
		return nil, route_err
	end
	routes = routes or {}
	local functions = lang_adapter.list_functions(proj.root)

	local fn_by_name = {}
	for _, fn in ipairs(functions) do
		fn_by_name[fn.name] = fn_by_name[fn.name] or {}
		table.insert(fn_by_name[fn.name], fn)
	end

	local inference = require("specforge.core.inference")
	local endpoints = {}
	local seen = {}

	for _, route in ipairs(routes) do
		local candidates = fn_by_name[route.handler_name] or {}
		local best_fn = nil
		local best_score = 0
		for _, fn in ipairs(candidates) do
			local s = score_match(fn, route)
			if s > best_score then
				best_score = s
				best_fn = fn
			end
		end

		if best_fn then
			local key = route.method .. ":" .. route.path .. ":" .. best_fn.file .. ":" .. best_fn.start_line
			if not seen[key] then
				seen[key] = true
				local ep = inference.build_endpoint({
					fn_info = best_fn,
					route = route,
					project = proj,
					lang_adapter = lang_adapter,
					fw_adapter = fw_adapter,
					gen_adapter = gen_adapter,
					mode = "discover",
				})
				table.insert(endpoints, ep)
			end
		else
			-- Route discovered without matching local function body
			local ep = endpoint_mod.new({
				name = endpoint_mod.inferred(route.handler_name, "framework", 0.8, "route registration"),
				method = endpoint_mod.inferred(route.method, "framework", 0.95, route.file .. ":" .. route.line),
				path = endpoint_mod.inferred(route.path, "framework", 0.95, route.file .. ":" .. route.line),
				raw_path = route.raw_path,
				metadata = {
					language = lang_adapter.name,
					framework = fw_adapter.name,
					generator = gen_adapter and gen_adapter.name or "",
					handler = route.handler_name,
					receiver = route.receiver_hint,
					file = route.file,
					start_line = route.line,
					end_line = route.line,
					route_file = route.file,
					route_line = route.line,
					middlewares = route.middlewares,
				},
			})
			table.insert(endpoints, ep)
		end
	end

	return endpoints
end

return M
