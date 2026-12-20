local C = require("specforge.adapters.common")

local LANG = "rust"
local M = { name = LANG }

local PRIMITIVES = {
	bool = true,
	char = true,
	str = true,
	String = true,
	u8 = true,
	u16 = true,
	u32 = true,
	u64 = true,
	u128 = true,
	usize = true,
	i8 = true,
	i16 = true,
	i32 = true,
	i64 = true,
	i128 = true,
	isize = true,
	f32 = true,
	f64 = true,
}

local function node_field(node, field, index)
	local nodes = node:field(field)
	return nodes[index or 1]
end

local function pattern_name(node, src)
	if not node then
		return "_"
	end
	local kind = node:type()
	if kind == "identifier" or kind == "self" then
		return C.ts.node_text(node, src)
	end
	if kind == "tuple_struct_pattern" then
		local name
		for child in node:iter_children() do
			if child:named() and child:type() ~= "type_identifier" then
				local candidate = pattern_name(child, src)
				if candidate ~= "_" then
					name = candidate
				end
			end
		end
		return name or "_"
	end
	for child in node:iter_children() do
		if child:named() then
			local name = pattern_name(child, src)
			if name ~= "_" then
				return name
			end
		end
	end
	return "_"
end

local function collect_params(parameters, src)
	local params = {}
	if not parameters then
		return params
	end
	for child in parameters:iter_children() do
		local kind = child:type()
		if kind == "parameter" or kind == "self_parameter" then
			local pattern = node_field(child, "pattern") or child:named_child(0)
			local type_node = node_field(child, "type")
			local name = kind == "self_parameter" and "self" or pattern_name(pattern, src)
			params[#params + 1] = {
				name = name,
				type = type_node and C.ts.node_text(type_node, src) or "Self",
			}
		end
	end
	return params
end

local function build_function(node, src)
	local name_node = node_field(node, "name")
	local return_node = node_field(node, "return_type")
	return vim.tbl_extend(
		"force",
		C.adapter.base_function_info(node, src, {
			comment_types = { comment = true, line_comment = true, block_comment = true },
		}),
		{
			name = name_node and C.ts.node_text(name_node, src) or "",
			params = collect_params(node_field(node, "parameters"), src),
			returns = return_node and { C.ts.node_text(return_node, src) } or {},
		}
	)
end

local parse_functions = C.adapter.make_parser(LANG, {
	kinds = { function_item = true },
	recursive = true,
	build = function(node, src, _, emit)
		emit(build_function(node, src))
	end,
})

local function type_fields(node, src)
	local fields = {}
	local declarations = C.ts.child_of_type(node, "field_declaration_list")
	if not declarations then
		return fields
	end
	for declaration in declarations:iter_children() do
		if declaration:type() == "field_declaration" then
			local name = node_field(declaration, "name")
			local type_node = node_field(declaration, "type")
			if name and type_node then
				fields[#fields + 1] = {
					name = C.ts.node_text(name, src),
					type = C.ts.node_text(type_node, src),
				}
			end
		end
	end
	return fields
end

local parse_types = C.adapter.make_parser(LANG, {
	kinds = { struct_item = true, enum_item = true, type_item = true },
	recursive = true,
	build = function(node, src, _, emit)
		local name = node_field(node, "name")
		if not name then
			for child in node:iter_children() do
				if child:type() == "type_identifier" then
					name = child
					break
				end
			end
		end
		if name then
			local row = node:range()
			emit({
				name = C.ts.node_text(name, src),
				kind = node:type() == "struct_item" and "struct" or "alias",
				fields = type_fields(node, src),
				file = src.file,
				line = row + 1,
			})
		end
	end,
})

local function is_test_file(path, project_root)
	if path:sub(-8) == "_test.rs" then
		return true
	end
	if project_root then
		local relative = path:sub(#project_root + 2)
		return relative:sub(1, 6) == "tests/"
	end
	return false
end

---Check whether the buffer or project uses Rust.
---@param ctx table Buffer/project context.
---@return boolean supported
function M.supports(ctx)
	return C.adapter.supports(ctx, { filetype = LANG, ext = ".rs", markers = { "Cargo.toml" } })
end

---Find the Rust function under the cursor.
---@param ctx SpecforgeContext Buffer context.
---@return SpecforgeFunctionInfo|nil function_info
function M.get_current_function(ctx)
	return C.adapter.current_function(ctx, parse_functions)
end

---List Rust functions in a project, excluding test modules by default.
---@param project_root string Cargo project root.
---@param opts? { include_tests?: boolean }
---@return SpecforgeFunctionInfo[] functions
function M.list_functions(project_root, opts)
	return C.adapter.list_functions(project_root, opts, {
		ext = ".rs",
		is_test = is_test_file,
		parse = parse_functions,
	})
end

---Resolve a Rust primitive or named struct/type from project source.
---@param project_root string Cargo project root.
---@param type_name string Rust type name, optionally wrapped in a generic.
---@param context_file? string File containing the reference.
---@return SpecforgeTypeInfo|nil type_info
function M.get_type_info(project_root, type_name, context_file)
	if type(type_name) ~= "string" or type_name == "" then
		return nil
	end
	local clean = type_name
	if clean:sub(1, 1) == "&" then
		clean = clean:sub(2)
	end
	if clean:sub(1, 4) == "mut " then
		clean = clean:sub(5)
	end
	local generic = clean:find("<", 1, true)
	if generic then
		clean = clean:sub(1, generic - 1)
	end
	local separator = clean:find("::", 1, true)
	if separator then
		clean = clean:sub(clean:find("::", 1, true) + 2)
	end
	if PRIMITIVES[clean] then
		return { name = clean, kind = "primitive", fields = {} }
	end
	return C.project.resolve_type({
		project_root = project_root,
		ext = ".rs",
		target = clean,
		qualified = separator ~= nil,
		context_file = context_file,
		skip_file = is_test_file,
		find = C.project.type_finder(parse_types, clean),
	})
end

return M
