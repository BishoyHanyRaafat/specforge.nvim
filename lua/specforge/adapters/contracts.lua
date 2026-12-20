local M = {}

---@class SpecforgeFunctionInfo
---@field name string
---@field receiver? string
---@field pkg? string
---@field file string
---@field start_line integer
---@field end_line integer
---@field params { name: string, type: string }[]
---@field returns string[]
---@field body_text string
---@field existing_doc_start? integer
---@field existing_doc_end? integer
---@field existing_doc_lines? string[]

---@class SpecforgeLanguageSource
---@field file string
---@field lines string[]
---@field ts_source integer|string  -- bufnr or full text, as accepted by vim.treesitter

---@class SpecforgeTypeField
---@field name string
---@field type string
---@field tags? table<string, string>

---@class SpecforgeTypeInfo
---@field name string
---@field pkg? string
---@field kind "struct"|"alias"|"primitive"|"interface"
---@field fields? SpecforgeTypeField[]
---@field file? string
---@field line? integer

---@class SpecforgeRouteInfo
---@field method string
---@field path string
---@field raw_path string
---@field handler_name string
---@field receiver_hint? string
---@field handler_expr string
---@field file string
---@field line integer
---@field middlewares string[]
---@field group_prefix? string

---@class SpecforgeHandlerAnalysis
---@field is_handler boolean
---@field parameters SpecforgeParameter[]
---@field request_body? SpecforgeRequestBody
---@field responses SpecforgeResponse[]
---@field tags? string[]
---@field accept? string[]
---@field produce? string[]
---@field security? SpecforgeSecurityRequirement[]
---@field middlewares? string[]

---@class SpecforgeLanguageAdapter
---@field name string
---@field supports fun(ctx: table): boolean
---@field get_current_function fun(ctx: table): SpecforgeFunctionInfo|nil
---@field list_functions fun(project_root: string, opts?: table): SpecforgeFunctionInfo[]
---@field get_type_info fun(project_root: string, type_name: string, context_file?: string): SpecforgeTypeInfo|nil

---@class SpecforgeFrameworkAdapter
---@field name string
---@field language string
---@field supports fun(ctx: table, project: table): boolean
---@field capabilities { current_route: boolean, route_discovery: boolean }
---@field get_current_route fun(fn_info: SpecforgeFunctionInfo, project: table, common: table, callback: fun(routes: SpecforgeRouteInfo[], err?: string)): any
---@field discover_routes? fun(project: table, common: table, lang_adapter: SpecforgeLanguageAdapter): SpecforgeRouteInfo[]|nil, string|nil
---@field analyze_handler fun(fn_info: SpecforgeFunctionInfo, project: table, lang_adapter: SpecforgeLanguageAdapter): SpecforgeHandlerAnalysis

---@class SpecforgeGeneratorAdapter
---@field name string
---@field languages string[]
---@field frameworks string[]
---@field parse_existing fun(lines: string[]): table|nil
---@field generate fun(endpoint: SpecforgeEndpoint, config: table): string[]
---@field update fun(endpoint: SpecforgeEndpoint, existing_lines: string[], config: table): string[]
---@field validate fun(endpoint: SpecforgeEndpoint, existing_lines: string[], lang_adapter: SpecforgeLanguageAdapter, project: table): table[]

local registry = {
	---@type table<string, SpecforgeLanguageAdapter>
	languages = {},
	---@type table<string, SpecforgeFrameworkAdapter>
	frameworks = {},
	---@type table<string, SpecforgeGeneratorAdapter>
	generators = {},
}

---@param adapter table
---@param kind string
---@param required_fields string[]
---@param required_methods string[]
local function assert_contract(adapter, kind, required_fields, required_methods)
	if type(adapter) ~= "table" then
		error(string.format("specforge: %s adapter must be a table", kind))
	end
	for _, field in ipairs(required_fields) do
		if adapter[field] == nil then
			error(string.format("specforge: %s adapter missing required field '%s'", kind, field))
		end
	end
	if type(adapter.name) ~= "string" or adapter.name == "" then
		error(string.format("specforge: %s adapter name must be a non-empty string", kind))
	end
	for _, method in ipairs(required_methods) do
		if type(adapter[method]) ~= "function" then
			error(string.format("specforge: %s adapter missing required method '%s'", kind, method))
		end
	end
end

---@param adapter SpecforgeLanguageAdapter
function M.register_language(adapter)
	assert_contract(adapter, "language", { "name" }, {
		"supports",
		"get_current_function",
		"list_functions",
		"get_type_info",
	})
	if
		type(adapter.supports) ~= "function"
		or type(adapter.list_functions) ~= "function"
		or type(adapter.get_type_info) ~= "function"
	then
		error("specforge: language adapter methods must be functions")
	end
	registry.languages[adapter.name] = adapter
end

---@param adapter SpecforgeFrameworkAdapter
function M.register_framework(adapter)
	assert_contract(adapter, "framework", { "name", "language", "capabilities" }, {
		"supports",
		"get_current_route",
		"analyze_handler",
	})
	if type(adapter.capabilities) ~= "table" or adapter.capabilities.current_route ~= true then
		error("specforge: framework adapter must declare current_route capability")
	end
	if
		type(adapter.language) ~= "string"
		or adapter.language == ""
		or type(adapter.supports) ~= "function"
		or type(adapter.analyze_handler) ~= "function"
	then
		error("specforge: framework adapter requires string language and function supports/analyze_handler")
	end
	if type(adapter.capabilities.route_discovery) ~= "boolean" then
		error("specforge: framework adapter must declare boolean route_discovery capability")
	end
	if adapter.capabilities.route_discovery ~= (type(adapter.discover_routes) == "function") then
		error("specforge: framework route_discovery capability must match discover_routes method")
	end
	if registry.languages[adapter.language] == nil then
		error("specforge: framework references unregistered language adapter '" .. adapter.language .. "'")
	end
	registry.frameworks[adapter.name] = adapter
end

---@param adapter SpecforgeGeneratorAdapter
function M.register_generator(adapter)
	assert_contract(adapter, "generator", { "name", "languages", "frameworks" }, {
		"parse_existing",
		"generate",
		"update",
		"validate",
	})
	if type(adapter.languages) ~= "table" or #adapter.languages == 0 then
		error("specforge: generator languages must be a non-empty array")
	end
	for _, language in ipairs(adapter.languages) do
		if type(language) ~= "string" or not registry.languages[language] then
			error("specforge: generator references unregistered language adapter '" .. tostring(language) .. "'")
		end
	end
	if type(adapter.frameworks) ~= "table" or #adapter.frameworks == 0 then
		error("specforge: generator frameworks must be a non-empty array")
	end
	for _, framework in ipairs(adapter.frameworks) do
		local registered = registry.frameworks[framework]
		if type(framework) ~= "string" or not registered then
			error("specforge: generator references unregistered framework adapter '" .. tostring(framework) .. "'")
		end
		if not vim.tbl_contains(adapter.languages, registered.language) then
			error("specforge: generator framework '" .. framework .. "' uses an unsupported language")
		end
	end
	registry.generators[adapter.name] = adapter
end

---Validate an adapter declaration using the registry's shape and compatibility rules.
---@param kind "language"|"framework"|"generator" Adapter category.
---@param adapter table Adapter declaration.
---@return boolean valid
---@return string|nil err
function M.validate(kind, adapter)
	local ok, err = pcall(function()
		if kind == "language" then
			assert_contract(
				adapter,
				"language",
				{ "name" },
				{ "supports", "get_current_function", "list_functions", "get_type_info" }
			)
		elseif kind == "framework" then
			assert_contract(
				adapter,
				"framework",
				{ "name", "language", "capabilities" },
				{ "supports", "get_current_route", "analyze_handler" }
			)
			if type(adapter.language) ~= "string" or adapter.language == "" then
				error("language must be a non-empty string")
			end
			if type(adapter.capabilities) ~= "table" or adapter.capabilities.current_route ~= true then
				error("current_route capability is required")
			end
			if
				type(adapter.capabilities.route_discovery) ~= "boolean"
				or adapter.capabilities.route_discovery ~= (type(adapter.discover_routes) == "function")
			then
				error("route_discovery capability must match discover_routes")
			end
			if not registry.languages[adapter.language] then
				error("framework language is not registered")
			end
		elseif kind == "generator" then
			assert_contract(
				adapter,
				"generator",
				{ "name", "languages", "frameworks" },
				{ "parse_existing", "generate", "update", "validate" }
			)
			if type(adapter.languages) ~= "table" or #adapter.languages == 0 then
				error("languages must be a non-empty array")
			end
			if type(adapter.frameworks) ~= "table" or #adapter.frameworks == 0 then
				error("frameworks must be a non-empty array")
			end
			for _, name in ipairs(adapter.languages) do
				if type(name) ~= "string" or not registry.languages[name] then
					error("generator references unregistered language '" .. tostring(name) .. "'")
				end
			end
			for _, name in ipairs(adapter.frameworks) do
				local framework = registry.frameworks[name]
				if type(name) ~= "string" or not framework then
					error("generator references unregistered framework '" .. tostring(name) .. "'")
				end
				if not vim.tbl_contains(adapter.languages, framework.language) then
					error("generator framework uses an unsupported language")
				end
			end
		else
			error("unknown adapter kind: " .. tostring(kind))
		end
	end)
	if not ok then
		return false, tostring(err)
	end
	return true, nil
end

---@param name string
---@return SpecforgeLanguageAdapter|nil
function M.get_language(name)
	return registry.languages[name]
end

---@param name string
---@return SpecforgeFrameworkAdapter|nil
function M.get_framework(name)
	return registry.frameworks[name]
end

---@param name string
---@return SpecforgeGeneratorAdapter|nil
function M.get_generator(name)
	return registry.generators[name]
end

---@return {
---   languages: string[],
---   frameworks: string[],
---   generators: string[],
---}
function M.list_registered()
	return {
		languages = vim.tbl_keys(registry.languages),
		frameworks = vim.tbl_keys(registry.frameworks),
		generators = vim.tbl_keys(registry.generators),
	}
end

function M.reset()
	registry.languages = {}
	registry.frameworks = {}
	registry.generators = {}
end

return M
