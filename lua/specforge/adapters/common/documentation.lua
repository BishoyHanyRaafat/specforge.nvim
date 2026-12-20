local treesitter = require("specforge.adapters.common.treesitter")

local M = {}

local DEFAULT_COMMENT_TYPES = {
	comment = true,
}

---@class SpecforgeDocOpts
---@field comment_types? table<string, boolean>
---@field skip_types? table<string, boolean>

---@class SpecforgeExistingDoc
---@field existing_doc_start? integer
---@field existing_doc_end? integer
---@field existing_doc_lines? string[]

---@param node TSNode
---@param opts? SpecforgeDocOpts
---@return integer|nil doc_start
---@return integer|nil doc_end
function M.find_doc_range(node, opts)
	opts = opts or {}

	local comment_types = opts.comment_types or DEFAULT_COMMENT_TYPES
	local skip_types = opts.skip_types or {}

	local expected_row = node:range()
	local first_row
	local last_row

	local prev = node:prev_sibling()

	while prev do
		local start_row, _, end_row = prev:range()

		if end_row + 1 ~= expected_row then
			break
		end

		local node_type = prev:type()

		if comment_types[node_type] then
			last_row = last_row or end_row
			first_row = start_row
		elseif not skip_types[node_type] then
			break
		end

		expected_row = start_row
		prev = prev:prev_sibling()
	end

	if not first_row then
		return nil, nil
	end

	return first_row + 1, last_row + 1
end

---@param node TSNode
---@param src SpecforgeLanguageSource
---@param opts? SpecforgeDocOpts
---@return SpecforgeExistingDoc
function M.existing_doc(node, src, opts)
	local doc_start, doc_end = M.find_doc_range(node, opts)

	if not doc_start then
		return {}
	end

	return {
		existing_doc_start = doc_start,
		existing_doc_end = doc_end,
		existing_doc_lines = vim.list_slice(src.lines, doc_start, doc_end),
	}
end

---@param fns SpecforgeFunctionInfo[]
---@param line integer
---@return SpecforgeFunctionInfo|nil
function M.function_at_cursor(fns, line)
	for _, fn in ipairs(fns) do
		local start_line = fn.existing_doc_start or fn.start_line

		if line >= start_line and line <= fn.end_line then
			return fn
		end
	end

	return nil
end

return M
