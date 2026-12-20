local source = require("specforge.adapters.common.source")
local treesitter = require("specforge.adapters.common.treesitter")
local documentation = require("specforge.adapters.common.documentation")
local project = require("specforge.adapters.common.project")

local M = {}

---@class SpecforgeParserSpec
---@field kinds table<string, boolean>
---@field recursive? boolean Walk nested declaration containers such as Rust modules.
---@field pkg? fun(root: TSNode, src: SpecforgeLanguageSource): string|nil
---@field build fun(node: TSNode, src: SpecforgeLanguageSource, pkg: string|nil, emit: fun(item: table)): table|table[]|nil

---@class SpecforgeLanguageOptions
---@field ext string
---@field is_test fun(path: string, project_root?: string): boolean
---@field parse fun(src: SpecforgeLanguageSource): SpecforgeFunctionInfo[]|nil

---@param lang string
---@param spec SpecforgeParserSpec
---@return fun(src: SpecforgeLanguageSource): table[]|nil
function M.make_parser(lang, spec)
	return function(src)
		local root = treesitter.parse(src, lang)

		if not root then
			return nil
		end

		local pkg = spec.pkg and spec.pkg(root, src) or nil
		local results = {}

		local function visit(node)
			if spec.kinds[node:type()] then
				local emitted = {}
				local function emit(item)
					if item ~= nil then
						emitted[#emitted + 1] = item
					end
				end
				local items = spec.build(node, src, pkg, emit)
				if #emitted > 0 then
					items = emitted
				end

				if items then
					-- Support one or multiple results per declaration.
					if items[1] ~= nil then
						vim.list_extend(results, items)
					else
						table.insert(results, items)
					end
				end
			end
			if spec.recursive then
				for child in node:iter_children() do
					visit(child)
				end
			end
		end
		for node in root:iter_children() do
			visit(node)
		end

		return results
	end
end

---@param node TSNode
---@param src SpecforgeLanguageSource
---@param doc_opts? SpecforgeDocOpts
---@return table
function M.base_function_info(node, src, doc_opts)
	local start_row, _, end_row = node:range()

	local info = {
		file = src.file,
		start_line = start_row + 1,
		end_line = end_row + 1,
		body_text = treesitter.field_text(node, "body", src),
	}

	return vim.tbl_extend("force", info, documentation.existing_doc(node, src, doc_opts))
end

---@param ctx table
---@param opts { filetype: string, ext: string, markers?: string[] }
---@return boolean
function M.supports(ctx, opts)
	if ctx.filetype == opts.filetype then
		return true
	end

	if ctx.file and vim.endswith(ctx.file, opts.ext) then
		return true
	end

	local root = ctx.project and ctx.project.root

	if not root then
		return false
	end

	for _, marker in ipairs(opts.markers or {}) do
		if vim.fn.filereadable(root .. "/" .. marker) == 1 then
			return true
		end
	end

	return false
end

---@param ctx table
---@param parse_functions fun(src: SpecforgeLanguageSource): SpecforgeFunctionInfo[]|nil
---@return SpecforgeFunctionInfo|nil
function M.current_function(ctx, parse_functions)
	local src = source.open_source(ctx.file, {
		bufnr = ctx.bufnr,
		lines = ctx.lines,
	})

	if not src then
		return nil
	end

	local functions = parse_functions(src)

	if not functions then
		return nil
	end

	local line = ctx.cursor and ctx.cursor.line or 1

	return documentation.function_at_cursor(functions, line)
end

---@param project_root string
---@param opts? { include_tests?: boolean }
---@param language_opts SpecforgeLanguageOptions
---@return SpecforgeFunctionInfo[]
function M.list_functions(project_root, opts, language_opts)
	local include_tests = opts and opts.include_tests

	return project.collect({
		project_root = project_root,
		ext = language_opts.ext,

		skip_file = function(path)
			return not include_tests and language_opts.is_test(path, project_root)
		end,

		parse = language_opts.parse,
	})
end

return M
