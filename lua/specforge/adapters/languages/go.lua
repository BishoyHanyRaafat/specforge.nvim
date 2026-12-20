local C = require("specforge.adapters.common")

local LANG = "go"

local M = {
	name = "go",
}

-- ---------------------------------------------------------------------------
-- Go-specific knowledge
-- ---------------------------------------------------------------------------

local PRIMITIVES = {
	string = true,
	bool = true,
	int = true,
	int8 = true,
	int16 = true,
	int32 = true,
	int64 = true,
	uint = true,
	uint8 = true,
	uint16 = true,
	uint32 = true,
	uint64 = true,
	float32 = true,
	float64 = true,
	byte = true,
	rune = true,
	any = true,
	["interface{}"] = true,
}

local FUNC_NODES = {
	function_declaration = true,
	method_declaration = true,
}

local TYPE_SPEC_NODES = {
	type_spec = true,
	type_alias = true,
}

---treesitter type node -> SpecforgeTypeInfo kind (anything else is an alias)
local TYPE_KINDS = {
	struct_type = "struct",
	interface_type = "interface",
}

local DOC_OPTS = { comment_types = { comment = true } }

---@param path string
---@return boolean
local function is_test_file(path)
	return path:sub(-8) == "_test.go"
end

---@param root TSNode
---@param src SpecforgeLanguageSource
---@return string|nil
local function package_name(root, src)
	local clause = C.ts.child_of_type(root, "package_clause")
	local ident = clause and clause:named_child(0)
	return ident and C.ts.node_text(ident, src) or nil
end

---Strip pointer, slice, array and variadic prefixes: `*[]*T`, `...T`, `[4]T` -> `T`.
---@param name string
---@return string
local function underlying_type_name(name)
	local changed = true
	while changed do
		changed = false
		if name:sub(1, 1) == "*" then
			name, changed = name:sub(2), true
		end
		if name:sub(1, 3) == "..." then
			name, changed = name:sub(4), true
		end
		if name:sub(1, 1) == "[" then
			local close = name:find("]", 2, true)
			if close then
				name, changed = name:sub(close + 1), true
			end
		end
	end
	return name
end

-- ---------------------------------------------------------------------------
-- Functions
-- ---------------------------------------------------------------------------

---Expand a parameter_list into { name, type } entries (`a, b int` -> two entries).
---@param list TSNode|nil
---@param src SpecforgeLanguageSource
---@return { name: string, type: string }[]
local function collect_params(list, src)
	local out = {}
	if not list then
		return out
	end
	for child in list:iter_children() do
		local ctype = child:type()
		if ctype == "parameter_declaration" or ctype == "variadic_parameter_declaration" then
			local type_text = C.ts.field_text(child, "type", src)
			if ctype == "variadic_parameter_declaration" then
				type_text = "..." .. type_text
			end
			local names = child:field("name")
			if #names == 0 then
				table.insert(out, { name = "_", type = type_text })
			else
				for _, n in ipairs(names) do
					table.insert(out, { name = C.ts.node_text(n, src), type = type_text })
				end
			end
		end
	end
	return out
end

---@param result TSNode|nil
---@param src SpecforgeLanguageSource
---@return string[]
local function collect_returns(result, src)
	if not result then
		return {}
	end
	if result:type() ~= "parameter_list" then
		return { C.ts.node_text(result, src) }
	end
	return vim.tbl_map(function(p)
		return p.type
	end, collect_params(result, src))
end

---@param node TSNode
---@param src SpecforgeLanguageSource
---@param pkg string|nil
---@return SpecforgeFunctionInfo
local function build_function(node, src, pkg)
	local receiver
	if node:type() == "method_declaration" then
		local recv = collect_params(node:field("receiver")[1], src)
		receiver = recv[1] and recv[1].type or nil
	end

	return vim.tbl_extend("force", C.adapter.base_function_info(node, src, DOC_OPTS), {
		name = C.ts.field_text(node, "name", src),
		receiver = receiver,
		pkg = pkg,
		params = collect_params(node:field("parameters")[1], src),
		returns = collect_returns(node:field("result")[1], src),
	})
end

local parse_functions = C.adapter.make_parser(LANG, {
	kinds = FUNC_NODES,
	pkg = package_name,
	build = function(node, src, pkg, emit)
		emit(build_function(node, src, pkg))
	end,
})

-- ---------------------------------------------------------------------------
-- Types
-- ---------------------------------------------------------------------------

---Parse a struct tag literal: `json:"id,omitempty" db:"id"` -> { json = "id,omitempty", db = "id" }
---@param raw string
---@return table<string, string>|nil
local function parse_tags(raw)
	local inner = raw
	if inner:sub(1, 1) == "`" or inner:sub(1, 1) == '"' then
		inner = inner:sub(2)
	end
	if inner:sub(-1) == "`" or inner:sub(-1) == '"' then
		inner = inner:sub(1, -2)
	end
	---@type table<string, string>
	local tags = {}
	local i = 1
	while i <= #inner do
		while i <= #inner and inner:sub(i, i) == " " do
			i = i + 1
		end
		local key_start = i
		while i <= #inner and inner:sub(i, i) ~= ":" and inner:sub(i, i) ~= " " do
			i = i + 1
		end
		local key = inner:sub(key_start, i - 1)
		if inner:sub(i, i) == ":" and inner:sub(i + 1, i + 1) == '"' then
			i = i + 2
			local value_start = i
			while i <= #inner and inner:sub(i, i) ~= '"' do
				if inner:sub(i, i) == "\\" then
					i = i + 1
				end
				i = i + 1
			end
			if key ~= "" then
				tags[key] = inner:sub(value_start, i - 1)
			end
			i = i + 1
		else
			while i <= #inner and inner:sub(i, i) ~= " " do
				i = i + 1
			end
		end
	end
	return next(tags) and tags or nil
end

---Name of an embedded field: the unqualified type name (`*pkg.Base` -> `Base`).
---@param type_text string
---@return string
local function embedded_name(type_text)
	local bare = type_text
	if bare:sub(1, 1) == "*" then
		bare = bare:sub(2)
	end
	local dot = bare:find(".", 1, true)
	if dot then
		bare = bare:sub(dot + 1)
	end
	return bare
end

---@param decl TSNode field_declaration
---@param src SpecforgeLanguageSource
---@return SpecforgeTypeField[]
local function build_fields(decl, src)
	local type_text = C.ts.field_text(decl, "type", src)
	local tag_node = decl:field("tag")[1]
	local tags = tag_node and parse_tags(C.ts.node_text(tag_node, src)) or nil

	local names = decl:field("name")
	if #names == 0 then
		return { { name = embedded_name(type_text), type = type_text, tags = tags } }
	end

	local fields = {}
	for _, n in ipairs(names) do
		table.insert(fields, { name = C.ts.node_text(n, src), type = type_text, tags = tags })
	end
	return fields
end

---@param struct_node TSNode
---@param src SpecforgeLanguageSource
---@return SpecforgeTypeField[]
local function struct_fields(struct_node, src)
	local fields = {}
	local list = C.ts.child_of_type(struct_node, "field_declaration_list")
	if not list then
		return fields
	end
	for decl in list:iter_children() do
		if decl:type() == "field_declaration" then
			vim.list_extend(fields, build_fields(decl, src))
		end
	end
	return fields
end

---@param spec TSNode type_spec / type_alias
---@param src SpecforgeLanguageSource
---@param pkg string|nil
---@return SpecforgeTypeInfo
local function build_type(spec, src, pkg)
	local type_node = spec:field("type")[1]
	local ttype = type_node and type_node:type() or ""
	local srow = spec:range()

	return {
		name = C.ts.field_text(spec, "name", src),
		pkg = pkg,
		kind = TYPE_KINDS[ttype] or "alias",
		fields = ttype == "struct_type" and struct_fields(type_node, src) or {},
		file = src.file,
		line = srow + 1,
	}
end

local parse_types = C.adapter.make_parser(LANG, {
	kinds = { type_declaration = true },
	pkg = package_name,
	build = function(decl, src, pkg, emit)
		for spec in decl:iter_children() do
			if TYPE_SPEC_NODES[spec:type()] then
				emit(build_type(spec, src, pkg))
			end
		end
	end,
})

-- ---------------------------------------------------------------------------
-- Adapter interface
-- ---------------------------------------------------------------------------

---@param ctx table
---@return boolean
function M.supports(ctx)
	return C.adapter.supports(ctx, { filetype = LANG, ext = ".go", markers = { "go.mod" } })
end

---@param ctx table
---@return SpecforgeFunctionInfo|nil
function M.get_current_function(ctx)
	return C.adapter.current_function(ctx, parse_functions)
end

---@param project_root string
---@param opts? { include_tests?: boolean }
---@return SpecforgeFunctionInfo[]
function M.list_functions(project_root, opts)
	return C.adapter.list_functions(project_root, opts, {
		ext = ".go",
		is_test = is_test_file,
		parse = parse_functions,
	})
end

---@param project_root string
---@param type_name string
---@param context_file? string
---@return SpecforgeTypeInfo|nil
function M.get_type_info(project_root, type_name, context_file)
	if not type_name or type_name == "" then
		return nil
	end

	local clean = underlying_type_name(type_name)
	if PRIMITIVES[clean] then
		return { name = clean, kind = "primitive", fields = {} }
	end
	if clean:sub(1, 4) == "map[" then
		return { name = clean, kind = "alias", fields = {} }
	end

	local dot = clean:find(".", 1, true)
	local pkg_hint, short_name
	if dot and not clean:find(".", dot + 1, true) then
		pkg_hint, short_name = clean:sub(1, dot - 1), clean:sub(dot + 1)
	end
	local target = short_name or clean

	return C.project.resolve_type({
		project_root = project_root,
		ext = ".go",
		target = target,
		qualified = pkg_hint ~= nil,
		context_file = context_file,
		lsp_client = "gopls",
		skip_file = is_test_file,
		find = C.project.type_finder(parse_types, target, pkg_hint),
	})
end

return M
