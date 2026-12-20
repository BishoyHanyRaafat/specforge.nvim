local endpoint = require("specforge.core.endpoint")
local parser = require("specforge.adapters.generators.swaggo.parse")

local M = {}
local severity = vim.diagnostic.severity

local function add(diags, line, level, code, message)
	diags[#diags + 1] = {
		relative_line = line or 1,
		severity = level,
		code = code,
		message = message,
	}
end

local function validate_duplicates(parsed, diags)
	for _, tag in ipairs({ "summary", "router" }) do
		if (parsed.tag_counts[tag] or 0) > 1 then
			add(
				diags,
				parsed.line_map[tag],
				severity.WARN,
				"DUPLICATE_TAG",
				"Duplicate @" .. tag .. " annotation in doc block"
			)
		end
	end
	local seen = {}
	for _, param in ipairs(parsed.parameters) do
		local key = param.location .. ":" .. param.name
		if seen[key] then
			add(
				diags,
				param.relative_line,
				severity.WARN,
				"DUPLICATE_PARAM",
				string.format("Duplicate @Param '%s' (%s)", param.name, param.location)
			)
		end
		seen[key] = true
	end
	return seen
end

local function validate_router(ep, parsed, diags)
	if not parsed.path or not parsed.method then
		add(diags, 1, severity.ERROR, "MISSING_ROUTER", "Missing @Router annotation")
		return parsed.path
	end
	if not endpoint.has_value(ep.path) or not endpoint.has_value(ep.method) then
		return parsed.path
	end
	local expected_path = endpoint.normalize_path(ep.path.value)
	local expected_method = ep.method.value:lower()
	if endpoint.normalize_path(parsed.path) ~= expected_path or parsed.method ~= expected_method then
		add(
			diags,
			parsed.line_map.router,
			severity.WARN,
			"STALE_ROUTER",
			string.format(
				"@Router '%s [%s]' does not match discovered route '%s [%s]'",
				parsed.path,
				parsed.method,
				expected_path,
				expected_method
			)
		)
	end
	return parsed.path
end

local function validate_path_params(ep, parsed, route_path, seen, diags)
	local expected = {}
	for _, name in ipairs(endpoint.extract_path_params(route_path)) do
		expected[name] = true
		if not seen["path:" .. name] then
			add(diags, 1, severity.WARN, "MISSING_PATH_PARAM", "Missing @Param for path parameter '" .. name .. "'")
		end
	end
	for _, param in ipairs(parsed.parameters) do
		if param.location == "path" and not expected[param.name] then
			add(
				diags,
				param.relative_line,
				severity.WARN,
				"EXTRA_PATH_PARAM",
				string.format("Path @Param '%s' is not present in route '%s'", param.name, route_path or "")
			)
		end
	end
end

local function validate_body(ep, parsed, diags)
	if not endpoint.has_value(ep.request_body) then
		return
	end
	local expected = ep.request_body.value.type_name
	for _, param in ipairs(parsed.parameters) do
		if param.location == "body" then
			if param.type ~= expected then
				add(
					diags,
					param.relative_line,
					severity.WARN,
					"MISMATCHED_BODY_TYPE",
					string.format("Body @Param type '%s' differs from bound type '%s'", param.type, expected)
				)
			end
			return
		end
	end
	add(
		diags,
		1,
		severity.WARN,
		"MISSING_BODY_PARAM",
		string.format("Handler binds '%s' but has no body @Param", expected)
	)
end

local function type_exists(adapter, project, ep, type_name)
	if type_name == "object" or type_name == "string" then
		return true
	end
	return adapter.get_type_info(project.root, type_name, ep.metadata.file) ~= nil
end

local function validate_types(ep, parsed, adapter, project, diags)
	if not adapter or type(adapter.get_type_info) ~= "function" then
		return
	end
	for _, param in ipairs(parsed.parameters) do
		if not type_exists(adapter, project, ep, param.type) then
			add(
				diags,
				param.relative_line,
				severity.ERROR,
				"UNKNOWN_TYPE",
				string.format("Referenced parameter type '%s' could not be resolved", param.type)
			)
		end
	end
	for _, response in ipairs(parsed.responses) do
		if response.type_name and not type_exists(adapter, project, ep, response.type_name) then
			add(
				diags,
				response.relative_line,
				severity.ERROR,
				"UNKNOWN_TYPE",
				string.format("Referenced response type '%s' could not be resolved", response.type_name)
			)
		end
	end
end

---Validate Swaggo comments against the inferred endpoint and language types.
---@param ep SpecforgeEndpoint Inferred endpoint facts.
---@param existing_lines string[] Existing Swaggo comment lines.
---@param lang_adapter SpecforgeLanguageAdapter Language type resolver.
---@param proj SpecforgeProject Project root and configuration.
---@return SpecforgeDiagnostic[] diagnostics
function M.validate(ep, existing_lines, lang_adapter, proj)
	local parsed = parser.parse(existing_lines)
	if not parsed then
		return {}
	end
	local diags = {}
	local seen = validate_duplicates(parsed, diags)
	validate_router(ep, parsed, diags)
	local route_path = endpoint.has_value(ep.path) and ep.path.value or parsed.path
	validate_path_params(ep, parsed, route_path, seen, diags)
	validate_body(ep, parsed, diags)
	validate_types(ep, parsed, lang_adapter, proj, diags)
	return diags
end

return M
