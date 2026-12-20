local common = require("specforge.adapters.common")
local endpoint = require("specforge.core.endpoint")

local M = {
	name = "axum",
	language = "rust",
	capabilities = { current_route = true, route_discovery = true },
}

local HTTP_METHODS = {
	get = "GET",
	post = "POST",
	put = "PUT",
	patch = "PATCH",
	delete = "DELETE",
	head = "HEAD",
	options = "OPTIONS",
	trace = "TRACE",
	connect = "CONNECT",
}

local function node_field(node, name)
	local values = node and node:field(name) or {}
	return values[1]
end

local function node_name(node, src)
	if not node then
		return ""
	end
	local value = common.ts.node_text(node, src)
	local last = value:find("::", 1, true)
	while last do
		value = value:sub(last + 2)
		last = value:find("::", 1, true)
	end
	local dot = value:find(".", 1, true)
	if dot then
		value = value:sub(dot + 1)
	end
	return value
end

local function call_name(call, src)
	if not call or call:type() ~= "call_expression" then
		return nil
	end
	local fn = node_field(call, "function")
	if not fn then
		return nil
	end
	if fn:type() == "field_expression" then
		return node_name(node_field(fn, "field") or fn:named_child(fn:named_child_count() - 1), src)
	end
	return node_name(fn, src)
end

local function call_args(call)
	local args = node_field(call, "arguments")
	local result = {}
	if args then
		for child in args:iter_children() do
			if child:named() then
				result[#result + 1] = child
			end
		end
	end
	return result
end

local function string_value(node, src)
	if not node then
		return nil
	end
	local raw = common.ts.node_text(node, src)
	if raw:sub(1, 1) == '"' and raw:sub(-1) == '"' then
		return raw:sub(2, -2)
	end
	return nil
end

local function is_test_file(path, root)
	if path:sub(-8) == "_test.rs" then
		return true
	end
	local relative = root and path:sub(#root + 2) or ""
	return relative:sub(1, 6) == "tests/"
end

local function handler_name(node, src)
	if not node then
		return nil
	end
	if node:type() == "call_expression" then
		local fn = node_field(node, "function")
		return handler_name(fn, src)
	end
	local name = node_name(node, src)
	if name == "" or HTTP_METHODS[name:lower()] then
		return nil
	end
	return name
end

local function append_route_handlers(node, src, routes, method_hint)
	if not node or node:type() ~= "call_expression" then
		return
	end
	local fn = node_field(node, "function")
	if fn and fn:type() == "field_expression" then
		local receiver = node_field(fn, "value")
		local method =
			HTTP_METHODS[node_name(node_field(fn, "field") or fn:named_child(fn:named_child_count() - 1), src):lower()]
		append_route_handlers(receiver, src, routes, method_hint)
		if method then
			local name = handler_name(call_args(node)[1], src)
			if name then
				routes[#routes + 1] = {
					method = method,
					handler_name = name,
					handler_expr = common.ts.node_text(call_args(node)[1], src),
				}
			end
		end
		return
	end
	local method = fn and HTTP_METHODS[node_name(fn, src):lower()]
	local args = call_args(node)
	local name = handler_name(args[1], src)
	if method and name then
		routes[#routes + 1] = { method = method, handler_name = name, handler_expr = common.ts.node_text(args[1], src) }
	end
end

local function join_path(prefix, path)
	local left = prefix or ""
	local right = path or ""
	if left == "" then
		return endpoint.normalize_path(right)
	end
	return endpoint.normalize_path(left .. "/" .. right) or "/"
end

local function nested_prefixes(node, src)
	local prefixes = {}
	local route_start, _, route_end = node:range()
	local parent = node:parent()
	while parent do
		if parent:type() == "call_expression" and call_name(parent, src) == "nest" then
			local args = call_args(parent)
			local nested_router = args[2]
			if nested_router then
				local nested_start, _, nested_end = nested_router:range()
				if route_start >= nested_start and route_end <= nested_end then
					local path = string_value(args[1], src)
					if path then
						prefixes[#prefixes + 1] = path
					end
				end
			end
		end
		parent = parent:parent()
	end
	local prefix = ""
	for index = #prefixes, 1, -1 do
		prefix = join_path(prefix, prefixes[index]) or prefix
	end
	return prefix
end

local function collect_file_routes(root, src)
	local routes = {}
	local function visit(node)
		if node:type() == "call_expression" and call_name(node, src) == "route" then
			local args = call_args(node)
			local path = string_value(args[1], src)
			if path and args[2] then
				local handlers = {}
				append_route_handlers(args[2], src, handlers)
				local prefix = nested_prefixes(node, src)
				local row = node:range()
				for _, handler in ipairs(handlers) do
					routes[#routes + 1] = {
						method = handler.method,
						path = join_path(prefix, path),
						raw_path = path,
						group_prefix = prefix,
						handler_name = handler.handler_name,
						handler_expr = handler.handler_expr,
						file = src.file,
						line = row + 1,
						middlewares = {},
					}
				end
			end
		end
		for child in node:iter_children() do
			visit(child)
		end
	end
	visit(root)
	return routes
end

---Detect Axum from Cargo metadata or the current Rust source.
---@param ctx table Buffer/project context.
---@param proj SpecforgeProject Project metadata.
---@return boolean supported
function M.supports(ctx, proj)
	local root = proj and proj.root or (ctx.project and ctx.project.root)
	if root then
		local cargo = common.source.read_file(root .. "/Cargo.toml")
		if cargo and cargo:find("axum", 1, true) then
			return true
		end
	end
	local lines = ctx.lines or {}
	return table.concat(lines, "\n"):find("axum", 1, true) ~= nil
end

---Discover Axum `.route()` calls, including chained methods and nested routers.
---@param proj SpecforgeProject Project to scan.
---@param common_api table Shared source and Tree-sitter services.
---@param _lang_adapter SpecforgeLanguageAdapter Rust language adapter.
---@return SpecforgeRouteInfo[] routes
---@return string|nil err
function M.discover_routes(proj, common_api, _lang_adapter)
	common_api = common_api or common
	local files, err = common_api.project.files(proj.root, ".rs")
	if err then
		return {}, err
	end
	local routes = {}
	for _, file in ipairs(files) do
		if not is_test_file(file, proj.root) then
			local src, source_err = common_api.source.open_source(file)
			if not src then
				return {}, source_err
			end
			local root, parse_err = common_api.ts.parse(src, "rust")
			if not root then
				return {}, parse_err
			end
			vim.list_extend(routes, collect_file_routes(root, src))
		end
	end
	return routes, nil
end

---Resolve current routes locally and deliver the framework contract callback.
---@param fn_info SpecforgeFunctionInfo Current Rust handler.
---@param proj SpecforgeProject Project containing router declarations.
---@param common_api table Shared source and Tree-sitter services.
---@param callback fun(routes: SpecforgeRouteInfo[], err?: string) Called once with matches or an error.
---@return nil
function M.get_current_route(fn_info, proj, common_api, callback)
	local routes, err = M.discover_routes(proj, common_api, require("specforge.adapters.languages.rust"))
	if err then
		callback({}, err)
		return
	end
	local matches = {}
	for _, route in ipairs(routes) do
		if route.handler_name == fn_info.name then
			matches[#matches + 1] = route
		end
	end
	callback(matches)
end

local function generic_inner(type_name, wrapper)
	local prefix = wrapper .. "<"
	if type_name:sub(1, #prefix) ~= prefix or type_name:sub(-1) ~= ">" then
		return nil
	end
	return type_name:sub(#prefix + 1, -2)
end

local function unwrap_type(type_name)
	local value = type_name
	local result_kind = "object"
	local result_type
	local body_type = generic_inner(value, "Result")
	if body_type then
		value = common.text.split_args(body_type)[1] or body_type
	end
	local json = generic_inner(value, "Json")
	if json then
		value, result_type = json, json
	end
	local vec = generic_inner(value, "Vec")
	if vec then
		value, result_type, result_kind = vec, vec, "array"
	end
	if value == "()" or value == "StatusCode" then
		return nil, "empty"
	end
	return result_type or value, result_kind
end

---Infer Axum extractors and successful JSON response types from a handler.
---@param fn_info SpecforgeFunctionInfo Rust handler declaration.
---@param proj SpecforgeProject Project used for extractor type fields.
---@param lang_adapter SpecforgeLanguageAdapter Rust type resolver.
---@return SpecforgeHandlerAnalysis analysis
function M.analyze_handler(fn_info, proj, lang_adapter)
	local analysis = { is_handler = true, parameters = {}, responses = {} }
	for _, param in ipairs(fn_info.params or {}) do
		local inner = generic_inner(param.type, "Path")
		if inner then
			local type_info = lang_adapter.get_type_info(proj.root, inner, fn_info.file)
			for _, field in ipairs(type_info and type_info.fields or {}) do
				analysis.parameters[#analysis.parameters + 1] = {
					name = field.name,
					location = "path",
					type = field.type,
					required = true,
					source = "ast",
					confidence = 0.85,
				}
			end
		end
		inner = generic_inner(param.type, "Query")
		if inner then
			local type_info = lang_adapter.get_type_info(proj.root, inner, fn_info.file)
			for _, field in ipairs(type_info and type_info.fields or {}) do
				analysis.parameters[#analysis.parameters + 1] = {
					name = field.name,
					location = "query",
					type = field.type,
					required = field.type:sub(1, 7) ~= "Option<",
					source = "ast",
					confidence = 0.85,
				}
			end
		end
		inner = generic_inner(param.type, "Json") or generic_inner(param.type, "Form")
		if inner then
			analysis.request_body = {
				type_name = inner,
				content_type = generic_inner(param.type, "Json") and "application/json"
					or "application/x-www-form-urlencoded",
				required = true,
				binding_kind = "json",
			}
		end
	end
	local return_type = fn_info.returns and fn_info.returns[1]
	if return_type and return_type ~= "" then
		local response_type, kind = unwrap_type(return_type)
		analysis.produce = response_type and { "application/json" } or nil
		analysis.responses[1] = {
			status_code = 200,
			type_name = response_type,
			kind = kind,
			source = "ast",
			confidence = 0.8,
		}
	end
	return analysis
end

return M
