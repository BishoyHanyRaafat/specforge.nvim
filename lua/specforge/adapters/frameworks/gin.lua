local endpoint_mod = require("specforge.core.endpoint")
local common = require("specforge.adapters.common")

local M = {
	name = "gin",
	language = "go",
	capabilities = { current_route = true, route_discovery = true },
}

local function load_buffer(filepath, common_api)
	local buffers = common_api.source.loaded_buffers()
	local bufnr = buffers[vim.fs.normalize(filepath)]
	if bufnr then
		return bufnr
	end
	local src = common_api.source.open_source(filepath)
	if not src then
		return nil
	end
	local ok, result = pcall(vim.fn.bufadd, filepath)
	if not ok then
		return nil, tostring(result)
	end
	bufnr = result
	local loaded, load_err = pcall(vim.fn.bufload, bufnr)
	if not loaded or not vim.api.nvim_buf_is_loaded(bufnr) then
		return nil, tostring(load_err or "buffer did not load")
	end
	return bufnr
end

---@param root TSNode Parsed Go syntax root.
---@param fn_info SpecforgeFunctionInfo Target function metadata.
---@param src SpecforgeLanguageSource Parsed source descriptor.
---@param common_api table Shared common API.
---@return { line: integer, character: integer }|nil position
local function declaration_position(root, fn_info, src, common_api)
	local found
	local function visit(node)
		if found then
			return
		end
		local kind = node:type()
		if kind == "function_declaration" or kind == "method_declaration" then
			local row = node:range()
			local name_node = node:field("name")[1]
			if
				row + 1 == fn_info.start_line
				and name_node
				and common_api.ts.node_text(name_node, src) == fn_info.name
			then
				local name_row, name_col = name_node:range()
				found = { line = name_row, character = name_col }
				return
			end
		end
		for child in node:iter_children() do
			visit(child)
		end
	end
	visit(root)
	return found
end

local HTTP_METHODS = {
	GET = "GET",
	POST = "POST",
	PUT = "PUT",
	PATCH = "PATCH",
	DELETE = "DELETE",
	HEAD = "HEAD",
	OPTIONS = "OPTIONS",
	Any = "ANY",
}

local HTTP_STATUS_MAP = {
	StatusOK = 200,
	StatusCreated = 201,
	StatusAccepted = 202,
	StatusNoContent = 204,
	StatusMovedPermanently = 301,
	StatusFound = 302,
	StatusBadRequest = 400,
	StatusUnauthorized = 401,
	StatusForbidden = 403,
	StatusNotFound = 404,
	StatusMethodNotAllowed = 405,
	StatusConflict = 409,
	StatusUnprocessableEntity = 422,
	StatusTooManyRequests = 429,
	StatusInternalServerError = 500,
	StatusBadGateway = 502,
	StatusServiceUnavailable = 503,
}

---@param base string
---@param suffix string
---@return string
local function join_paths(base, suffix)
	local b = base or ""
	local s = suffix or ""
	if b == "" or b == "/" then
		if s == "" then
			return "/"
		end
		return s:sub(1, 1) == "/" and s or ("/" .. s)
	end
	if s == "" or s == "/" then
		return b:sub(1, 1) == "/" and b or ("/" .. b)
	end
	local joined = b:gsub("/+$", "") .. "/" .. s:gsub("^/+", "")
	joined = joined:gsub("//+", "/")
	return joined:sub(1, 1) == "/" and joined or ("/" .. joined)
end

---@param arg_str string
---@return string[]
local function split_args(arg_str)
	local args = {}
	local cur = {}
	local depth_p, depth_b, depth_c = 0, 0, 0
	local in_quote = nil
	local i = 1
	local len = #arg_str

	while i <= len do
		local ch = arg_str:sub(i, i)
		if in_quote then
			table.insert(cur, ch)
			if ch == "\\" and in_quote ~= "`" and i < len then
				i = i + 1
				table.insert(cur, arg_str:sub(i, i))
			elseif ch == in_quote then
				in_quote = nil
			end
		else
			if ch == '"' or ch == "'" or ch == "`" then
				in_quote = ch
				table.insert(cur, ch)
			elseif ch == "(" then
				depth_p = depth_p + 1
				table.insert(cur, ch)
			elseif ch == ")" then
				depth_p = math.max(0, depth_p - 1)
				table.insert(cur, ch)
			elseif ch == "[" then
				depth_b = depth_b + 1
				table.insert(cur, ch)
			elseif ch == "]" then
				depth_b = math.max(0, depth_b - 1)
				table.insert(cur, ch)
			elseif ch == "{" then
				depth_c = depth_c + 1
				table.insert(cur, ch)
			elseif ch == "}" then
				depth_c = math.max(0, depth_c - 1)
				table.insert(cur, ch)
			elseif ch == "," and depth_p == 0 and depth_b == 0 and depth_c == 0 then
				table.insert(args, (table.concat(cur):gsub("^%s+", ""):gsub("%s+$", "")))
				cur = {}
			else
				table.insert(cur, ch)
			end
		end
		i = i + 1
	end

	local last = table.concat(cur):gsub("^%s+", ""):gsub("%s+$", "")
	if last ~= "" then
		table.insert(args, last)
	end
	return args
end

---@param s string|nil
---@return string|nil
local function unquote(s)
	if not s then
		return nil
	end
	local q = s:match('^"(.*)"$') or s:match("^`(.*)`$")
	return q
end

---@param expr string
---@return string
local function clean_middleware_name(expr)
	local trimmed = expr:gsub("^%s+", ""):gsub("%s+$", "")
	-- Strip trailing call parens like `middleware.Auth()` -> `middleware.Auth`
	local base = trimmed:match("^([%w_%.]+)%s*%(") or trimmed
	return base
end

---@param expr string
---@return string|nil, string|nil
local function parse_handler_expr(expr)
	local trimmed = expr:gsub("^%s+", ""):gsub("%s+$", "")
	if trimmed:match("^func%s*%(") then
		return nil, nil
	end
	local recv, name = trimmed:match("^([%a_][%w_%.]*)%.([%a_][%w_]*)$")
	if recv and name then
		return name, recv
	end
	local fn_only = trimmed:match("^([%a_][%w_]*)$")
	if fn_only then
		return fn_only, nil
	end
	return nil, nil
end

---@param filepath string
---@return string|nil
---@param ctx table
---@param proj SpecforgeProject
---@return boolean
function M.supports(ctx, proj)
	local root = proj and proj.root or (ctx.project and ctx.project.root)

	if root then
		local gomod = common.source.read_file(root .. "/go.mod")
		if gomod and gomod:find("github.com/gin-gonic/gin", 1, true) then
			return true
		end
	end

	if ctx.lines then
		local text = table.concat(ctx.lines, "\n")
		return text:find("gin.Context", 1, true) ~= nil or text:find("github.com/gin-gonic/gin", 1, true) ~= nil
	end

	return false
end

---Scan a single file's lines with known initial group bindings (used for helper functions too).
---@param lines string[]
---@param filepath string
---@param initial_groups? table<string, { prefix: string, middlewares: string[] }>
---@param propagated_calls? table[]
---@return SpecforgeRouteInfo[], table[]
local function scan_file_routes(lines, filepath, initial_groups, propagated_calls)
	local routes = {}
	local calls = propagated_calls or {}
	local groups = vim.deepcopy(initial_groups or {})

	for line_no, raw in ipairs(lines) do
		local line = raw:gsub("//.*$", "")

		-- 1. Router initialization: r := gin.Default() / r := gin.New()
		local rvar = line:match("^%s*([%a_][%w_]*)%s*:?=%s*gin%.%w+%(")
		if rvar then
			groups[rvar] = { prefix = "", middlewares = {} }
		end

		-- 2. Group creation: posts := api.Group("/posts", mw1)
		local gvar, parent_var, gargs = line:match("^%s*([%a_][%w_]*)%s*:?=%s*([%a_][%w_]*)%.Group%((.+)%)")
		if gvar and parent_var and gargs then
			local args = split_args(gargs)
			local seg = unquote(args[1]) or ""
			local parent = groups[parent_var] or { prefix = "", middlewares = {} }
			local mws = vim.deepcopy(parent.middlewares)
			for i = 2, #args do
				table.insert(mws, clean_middleware_name(args[i]))
			end
			groups[gvar] = {
				prefix = join_paths(parent.prefix, seg),
				middlewares = mws,
			}
		end

		-- 3. Middleware registration: posts.Use(mw1, mw2)
		local uvar, uargs = line:match("^%s*([%a_][%w_]*)%.Use%((.+)%)")
		if uvar and uargs then
			groups[uvar] = groups[uvar] or { prefix = "", middlewares = {} }
			for _, arg in ipairs(split_args(uargs)) do
				table.insert(groups[uvar].middlewares, clean_middleware_name(arg))
			end
		end

		-- 4. Standard route methods: group.POST("/path", mw, handler.Method)
		local recv, method_name, rargs = line:match("^%s*([%a_][%w_]*)%.([%a]+)%((.+)%)")
		if recv and method_name and rargs then
			local http_method = HTTP_METHODS[method_name]
			if http_method then
				local args = split_args(rargs)
				local seg = unquote(args[1])
				if seg ~= nil and #args >= 2 then
					local grp = groups[recv] or { prefix = "", middlewares = {} }
					local full_raw = join_paths(grp.prefix, seg)
					local mws = vim.deepcopy(grp.middlewares)
					for i = 2, #args - 1 do
						table.insert(mws, clean_middleware_name(args[i]))
					end
					local handler_expr = args[#args]
					local hname, hrecv = parse_handler_expr(handler_expr)
					if hname then
						table.insert(routes, {
							method = http_method,
							path = endpoint_mod.normalize_path(full_raw),
							raw_path = full_raw,
							handler_name = hname,
							receiver_hint = hrecv,
							handler_expr = handler_expr,
							file = filepath,
							line = line_no,
							middlewares = mws,
							group_prefix = grp.prefix ~= "" and grp.prefix or nil,
						})
					end
				end
			elseif method_name == "Handle" then
				local args = split_args(rargs)
				local explicit_method = unquote(args[1])
				local seg = unquote(args[2])
				if explicit_method and seg ~= nil and #args >= 3 then
					local grp = groups[recv] or { prefix = "", middlewares = {} }
					local full_raw = join_paths(grp.prefix, seg)
					local mws = vim.deepcopy(grp.middlewares)
					for i = 3, #args - 1 do
						table.insert(mws, clean_middleware_name(args[i]))
					end
					local handler_expr = args[#args]
					local hname, hrecv = parse_handler_expr(handler_expr)
					if hname then
						table.insert(routes, {
							method = string.upper(explicit_method),
							path = endpoint_mod.normalize_path(full_raw),
							raw_path = full_raw,
							handler_name = hname,
							receiver_hint = hrecv,
							handler_expr = handler_expr,
							file = filepath,
							line = line_no,
							middlewares = mws,
							group_prefix = grp.prefix ~= "" and grp.prefix or nil,
						})
					end
				end
			end
		end

		-- 5. Helper call propagation: RegisterPostRoutes(posts, h) or RegisterPostRoutes(api.Group("/posts"), h)
		local fn_call, call_args = line:match("^%s*([%a_][%w_%.]*)%((.+)%)%s*$")
		if fn_call and call_args and not fn_call:match("%.") then
			local args = split_args(call_args)
			for idx, arg in ipairs(args) do
				local inline_parent, inline_gargs = arg:match("^([%a_][%w_]*)%.Group%((.+)%)$")
				if inline_parent and inline_gargs then
					local g_parts = split_args(inline_gargs)
					local seg = unquote(g_parts[1]) or ""
					local parent = groups[inline_parent] or { prefix = "", middlewares = {} }
					local mws = vim.deepcopy(parent.middlewares)
					for k = 2, #g_parts do
						table.insert(mws, clean_middleware_name(g_parts[k]))
					end
					table.insert(calls, {
						fn_name = fn_call,
						arg_index = idx,
						group = { prefix = join_paths(parent.prefix, seg), middlewares = mws },
					})
				elseif groups[arg] then
					table.insert(calls, {
						fn_name = fn_call,
						arg_index = idx,
						group = vim.deepcopy(groups[arg]),
					})
				end
			end
		end
	end

	return routes, calls
end

---@param proj SpecforgeProject Project to scan.
---@param common_api table Shared source and project helpers.
---@param lang_adapter SpecforgeLanguageAdapter Language adapter used for helper registrations.
---@return SpecforgeRouteInfo[] routes
---@return string|nil err
function M.discover_routes(proj, common_api, lang_adapter)
	common_api = common_api or common
	local files, files_err = common_api.project.files(proj.root, ".go")
	if files_err then
		return {}, files_err
	end
	local file_lines = {}
	local all_routes = {}
	local propagated_calls = {}

	for _, filepath in ipairs(files) do
		if filepath:sub(-8) ~= "_test.go" then
			local txt, read_err = common_api.source.read_file(filepath)
			if txt then
				local lines = vim.split(txt, "\n", { plain = true })
				file_lines[filepath] = lines
				local routes, calls = scan_file_routes(lines, filepath, {}, propagated_calls)
				for _, r in ipairs(routes) do
					table.insert(all_routes, r)
				end
				propagated_calls = calls
			elseif read_err then
				return {}, read_err
			end
		end
	end

	-- Second pass: apply propagated router/group arguments into helper functions (e.g. RegisterPostRoutes(rg *gin.RouterGroup))
	if #propagated_calls > 0 and lang_adapter and lang_adapter.list_functions then
		local fns = lang_adapter.list_functions(proj.root)
		local fn_by_name = {}
		for _, fn in ipairs(fns) do
			fn_by_name[fn.name] = fn_by_name[fn.name] or {}
			table.insert(fn_by_name[fn.name], fn)
		end

		local seen_by_loc = {}
		for idx, r in ipairs(all_routes) do
			seen_by_loc[r.file .. ":" .. r.line .. ":" .. r.method] = idx
		end

		for _, call in ipairs(propagated_calls) do
			local matches = fn_by_name[call.fn_name]
			if matches then
				for _, fn in ipairs(matches) do
					local param = fn.params[call.arg_index]
					if
						param
						and param.name ~= ""
						and (param.type:find("Router", 1, true) or param.type:find("gin.", 1, true))
					then
						local lines = file_lines[fn.file]
						if lines then
							local slice = {}
							for idx = fn.start_line, fn.end_line do
								table.insert(slice, lines[idx])
							end
							local sub_routes = scan_file_routes(slice, fn.file, { [param.name] = call.group })
							for _, sr in ipairs(sub_routes) do
								sr.line = fn.start_line + sr.line - 1
								local loc_key = sr.file .. ":" .. sr.line .. ":" .. sr.method
								local existing_idx = seen_by_loc[loc_key]
								if existing_idx then
									all_routes[existing_idx] = sr
								else
									table.insert(all_routes, sr)
									seen_by_loc[loc_key] = #all_routes
								end
							end
						end
					end
				end
			end
		end
	end

	return all_routes, nil
end

---Resolve variable's Go type from declarations in function body.
---@param body string
---@param var_name string
---@return string|nil
local function resolve_var_type(body, var_name)
	if not var_name or var_name == "" then
		return nil
	end
	local esc = var_name:gsub("([^%w])", "%%%1")

	-- var req CreatePostRequest / var req []PostResponse
	local declared = body:match("var%s+" .. esc .. "%s+([%*%[%]%w_%.]+)")
	if declared then
		return declared
	end

	-- req := CreatePostRequest{...} or req := &CreatePostRequest{...}
	local lit = body:match(esc .. "%s*:=%s*&?([%[%]]*[%a_][%w_%.]*)%s*{")
	if lit and lit ~= "gin.H" then
		return lit
	end

	-- req := new(CreatePostRequest)
	local new_t = body:match(esc .. "%s*:=%s*new%(([%w_%.]+)%)")
	if new_t then
		return new_t
	end

	return nil
end

---@param status_expr string
---@return integer|nil
local function resolve_status_code(status_expr)
	local trimmed = status_expr:gsub("^%s+", ""):gsub("%s+$", "")
	local num = tonumber(trimmed)
	if num then
		return num
	end
	local const_name = trimmed:match("^http%.([%w_]+)$")
	if const_name and HTTP_STATUS_MAP[const_name] then
		return HTTP_STATUS_MAP[const_name]
	end
	return nil
end

---@param struct_type SpecforgeTypeInfo
---@param tag_key string
---@param location string
---@return SpecforgeParameter[]
local function params_from_struct(struct_type, tag_key, location)
	local out = {}
	if not struct_type or not struct_type.fields then
		return out
	end
	for _, field in ipairs(struct_type.fields) do
		local tag_val = field.tags and field.tags[tag_key]
		local name = tag_val and tag_val:match("^([^,]+)") or field.name:lower()
		if name ~= "-" and name ~= "" then
			local binding_tag = field.tags and field.tags.binding or ""
			local required = location == "path" or binding_tag:find("required", 1, true) ~= nil
			table.insert(out, {
				name = name,
				location = location,
				type = field.type,
				required = required,
				source = "ast",
				confidence = 0.85,
			})
		end
	end
	return out
end

---@param fn_info SpecforgeFunctionInfo
---@param proj SpecforgeProject Project to scan.
---@param common_api table Shared project and source services.
---@param lang_adapter SpecforgeLanguageAdapter Language adapter used for helper registrations.
---@return SpecforgeHandlerAnalysis
function M.analyze_handler(fn_info, proj, lang_adapter)
	local ctx_var
	for _, p in ipairs(fn_info.params or {}) do
		if p.type:find("gin%.Context") then
			ctx_var = p.name ~= "" and p.name or "c"
			break
		end
	end

	local is_handler = ctx_var ~= nil
	local parameters = {}
	local responses = {}
	local request_body = nil
	local accept = {}
	local produce = {}
	local body = fn_info.body_text or ""

	if not is_handler then
		return {
			is_handler = false,
			parameters = {},
			responses = {},
		}
	end

	local c_esc = ctx_var:gsub("([^%w])", "%%%1")

	-- Path parameters: c.Param("id")
	for pname in body:gmatch(c_esc .. '%.Param%(%s*"([^"]+)"%s*%)') do
		table.insert(parameters, {
			name = pname,
			location = "path",
			type = "string",
			required = true,
			source = "ast",
			confidence = 0.9,
		})
	end

	-- Query parameters: c.Query("page"), c.DefaultQuery("page", "1"), c.GetQuery("q")
	for qname in body:gmatch(c_esc .. '%.Query%(%s*"([^"]+)"%s*%)') do
		table.insert(parameters, {
			name = qname,
			location = "query",
			type = "string",
			required = false,
			source = "ast",
			confidence = 0.9,
		})
	end
	for qname, def in body:gmatch(c_esc .. '%.DefaultQuery%(%s*"([^"]+)"%s*,%s*"([^"]*)"%s*%)') do
		table.insert(parameters, {
			name = qname,
			location = "query",
			type = "string",
			required = false,
			default = def,
			source = "ast",
			confidence = 0.9,
		})
	end
	for qname in body:gmatch(c_esc .. '%.GetQuery%(%s*"([^"]+)"%s*%)') do
		table.insert(parameters, {
			name = qname,
			location = "query",
			type = "string",
			required = false,
			source = "ast",
			confidence = 0.9,
		})
	end

	-- Header parameters: c.GetHeader("Authorization")
	for hname in body:gmatch(c_esc .. '%.GetHeader%(%s*"([^"]+)"%s*%)') do
		table.insert(parameters, {
			name = hname,
			location = "header",
			type = "string",
			required = false,
			source = "ast",
			confidence = 0.85,
		})
	end

	-- JSON / general body binding
	local bind_patterns = {
		{ pat = c_esc .. "%.ShouldBindJSON%(%s*&?([%a_][%w_]*)%s*%)", kind = "json", ct = "application/json" },
		{ pat = c_esc .. "%.BindJSON%(%s*&?([%a_][%w_]*)%s*%)", kind = "json", ct = "application/json" },
		{ pat = c_esc .. "%.ShouldBind%(%s*&?([%a_][%w_]*)%s*%)", kind = "json", ct = "application/json" },
		{ pat = c_esc .. "%.Bind%(%s*&?([%a_][%w_]*)%s*%)", kind = "json", ct = "application/json" },
	}
	for _, bp in ipairs(bind_patterns) do
		local var_name = body:match(bp.pat)
		if var_name then
			local typ = resolve_var_type(body, var_name)
			if typ then
				request_body = {
					type_name = typ,
					content_type = bp.ct,
					required = true,
					binding_kind = bp.kind,
				}
				table.insert(accept, bp.kind)
				break
			end
		end
	end

	-- Struct-based query / uri / header binding
	for var_name in body:gmatch(c_esc .. "%.ShouldBindQuery%(%s*&?([%a_][%w_]*)%s*%)") do
		local typ = resolve_var_type(body, var_name)
		if typ and lang_adapter then
			local tinfo = lang_adapter.get_type_info(proj.root, typ, fn_info.file)
			if tinfo then
				for _, p in ipairs(params_from_struct(tinfo, "form", "query")) do
					table.insert(parameters, p)
				end
			end
		end
	end
	for var_name in body:gmatch(c_esc .. "%.ShouldBindUri%(%s*&?([%a_][%w_]*)%s*%)") do
		local typ = resolve_var_type(body, var_name)
		if typ and lang_adapter then
			local tinfo = lang_adapter.get_type_info(proj.root, typ, fn_info.file)
			if tinfo then
				for _, p in ipairs(params_from_struct(tinfo, "uri", "path")) do
					table.insert(parameters, p)
				end
			end
		end
	end
	for var_name in body:gmatch(c_esc .. "%.ShouldBindHeader%(%s*&?([%a_][%w_]*)%s*%)") do
		local typ = resolve_var_type(body, var_name)
		if typ and lang_adapter then
			local tinfo = lang_adapter.get_type_info(proj.root, typ, fn_info.file)
			if tinfo then
				for _, p in ipairs(params_from_struct(tinfo, "header", "header")) do
					table.insert(parameters, p)
				end
			end
		end
	end

	-- Responses: c.JSON(status, payload), c.IndentedJSON, c.PureJSON, c.AbortWithStatusJSON
	local json_methods = { "JSON", "IndentedJSON", "PureJSON", "AbortWithStatusJSON" }
	for _, jm in ipairs(json_methods) do
		for call_args in body:gmatch(c_esc .. "%." .. jm .. "%(([^%)]+)%)") do
			local args = split_args(call_args)
			if #args >= 2 then
				local code = resolve_status_code(args[1])
				local payload = args[2]
				if code then
					local kind = "object"
					local type_name = nil
					local conf = 0.75

					local lit_type = payload:match("^&?([%[%]]*[%a_][%w_%.]*)%s*{")
					if lit_type and lit_type ~= "gin.H" and not lit_type:match("^map%[") then
						type_name = lit_type
						conf = 0.9
					elseif payload:match("^[%a_][%w_]*$") then
						local resolved = resolve_var_type(body, payload)
						if resolved then
							type_name = resolved
							conf = 0.85
						end
					end

					if type_name and type_name:sub(1, 2) == "[]" then
						kind = "array"
					end

					table.insert(responses, {
						status_code = code,
						type_name = type_name,
						kind = kind,
						source = "ast",
						confidence = conf,
					})
					if #produce == 0 then
						table.insert(produce, "json")
					end
				end
			end
		end
	end

	-- c.Status(http.StatusNoContent) / c.AbortWithStatus(...)
	for _, sm in ipairs({ "Status", "AbortWithStatus" }) do
		for status_arg in body:gmatch(c_esc .. "%." .. sm .. "%(([^%)]+)%)") do
			local code = resolve_status_code(status_arg)
			if code then
				table.insert(responses, {
					status_code = code,
					kind = "empty",
					source = "ast",
					confidence = 0.9,
				})
			end
		end
	end

	-- Project-configured response helpers (e.g. `common.BadRequest(c, err)`)
	local helpers = proj and proj.config and proj.config.defaults and proj.config.defaults.response_helpers or {}
	for helper_name, helper_spec in pairs(helpers) do
		local escaped = helper_name:gsub("([^%w])", "%%%1")
		if body:match(escaped .. "%s*%(") then
			table.insert(responses, {
				status_code = helper_spec.code or helper_spec.status_code,
				type_name = helper_spec.type or helper_spec.type_name,
				kind = helper_spec.kind or "object",
				description = helper_spec.description,
				source = "config",
				confidence = 0.95,
			})
		end
	end

	return {
		is_handler = true,
		parameters = parameters,
		request_body = request_body,
		responses = responses,
		accept = #accept > 0 and accept or nil,
		produce = #produce > 0 and produce or nil,
	}
end

---@param fn_info SpecforgeFunctionInfo Current function declaration.
---@param proj SpecforgeProject Project containing route registrations.
---@param common_api table Shared source, Tree-sitter, and LSP services.
---@param callback fun(routes: SpecforgeRouteInfo[], err?: string) Called once with matching routes or an error.
---@return integer|nil request_id
function M.get_current_route(fn_info, proj, common_api, callback)
	common_api = common_api or common
	local function local_routes(reason)
		local ok, routes = pcall(M.discover_routes, proj, common_api, require("specforge.adapters.languages.go"))
		if not ok then
			callback({}, (reason and (reason .. "; ") or "") .. "local route scan failed: " .. tostring(routes))
			return
		end
		local matches = {}
		for _, route in ipairs(routes or {}) do
			if route.handler_name == fn_info.name then
				matches[#matches + 1] = route
			end
		end
		callback(matches)
	end
	local bufnr, buffer_err = load_buffer(fn_info.file, common_api)

	if not bufnr then
		local_routes("Unable to load function source file: " .. tostring(buffer_err))
		return nil
	end

	local declaration_src = {
		file = fn_info.file,
		lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false),
		ts_source = bufnr,
	}

	local declaration_root, parse_err = common_api.ts.parse(declaration_src, "go")

	if not declaration_root then
		local_routes(parse_err or "Unable to parse Go source")
		return nil
	end

	local position = declaration_position(declaration_root, fn_info, declaration_src, common_api)

	if not position then
		local_routes("Unable to locate function declaration")
		return nil
	end

	return common_api.lsp.find_references({
		bufnr = bufnr,
		position = position,
		client_name = "gopls",
		include_declaration = false,
	}, function(references, err)
		if err then
			local_routes("gopls unavailable: " .. tostring(err))
			return
		end

		local routes = {}
		local seen = {}

		for _, reference in ipairs(references) do
			local reference_bufnr = load_buffer(reference.file, common_api)

			if reference_bufnr then
				local src = {
					file = reference.file,
					lines = vim.api.nvim_buf_get_lines(reference_bufnr, 0, -1, false),
					ts_source = reference_bufnr,
				}

				local root = common_api.ts.parse(src, "go")

				if root then
					local row = reference.line - 1
					local col = reference.character

					local node = root:named_descendant_for_range(row, col, row, col + 1)

					if node then
						local call = enclosing_route_call(node, src, row, col)

						if call then
							local groups = collect_group_prefixes(root, src)

							local route = parse_route_call(call, src, fn_info, groups, reference)

							if route then
								local key = table.concat({
									route.file,
									route.line,
									route.method,
									route.path,
								}, ":")

								if not seen[key] then
									seen[key] = true
									routes[#routes + 1] = route
								end
							end
						end
					end
				end
			end
		end

		table.sort(routes, function(a, b)
			if a.file ~= b.file then
				return a.file < b.file
			end

			return a.line < b.line
		end)

		callback(routes)
	end)
end
return M
