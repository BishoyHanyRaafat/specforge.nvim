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
---@param lang_adapter SpecforgeLanguageAdapter Language adapter used for request type lookup.
---@return SpecforgeHandlerAnalysis
local function analyze_handler(fn_info, proj, lang_adapter)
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

return { analyze_handler = analyze_handler }
