local M = {}

---@param src SpecforgeLanguageSource
---@param lang string
---@return vim.treesitter.LanguageTree|nil
local function create_parser(src, lang)
	local ok, parser

	if type(src.ts_source) == "number" then
		ok, parser = pcall(vim.treesitter.get_parser, src.ts_source, lang, { error = false })
	else
		ok, parser = pcall(vim.treesitter.get_string_parser, src.ts_source, lang)
	end

	if not ok then
		return nil, tostring(parser)
	end

	return parser, nil
end

---@param src SpecforgeLanguageSource
---@param lang string
---@return TSNode|nil
---Parse a source descriptor with Tree-sitter and return an actionable parser error.
---@param src SpecforgeLanguageSource Source descriptor from `common.source`.
---@param lang string Installed Tree-sitter language name.
---@return TSNode|nil root Root node when parsing succeeds.
---@return string|nil err Missing source, parser, or parse failure.
function M.parse(src, lang)
	if type(src) ~= "table" or src.ts_source == nil then
		return nil, "Tree-sitter source is missing"
	end
	local parser, err = create_parser(src, lang)

	if not parser then
		return nil, ("Tree-sitter parser for %s is unavailable: %s"):format(lang, err or "unknown error")
	end

	local ok, trees = pcall(parser.parse, parser)
	if not ok then
		return nil, "Tree-sitter parse failed: " .. tostring(trees)
	end
	local tree = trees and trees[1]
	if not tree then
		return nil, "Tree-sitter returned no syntax tree"
	end
	return tree:root(), nil
end

---@param node TSNode|nil
---@param src SpecforgeLanguageSource
---@return string
function M.node_text(node, src)
	if not node then
		return ""
	end

	return vim.treesitter.get_node_text(node, src.ts_source)
end

---@param node TSNode
---@param field string
---@param src SpecforgeLanguageSource
---@return string
function M.field_text(node, field, src)
	local field_nodes = node:field(field)

	return M.node_text(field_nodes[1], src)
end

---@param node TSNode
---@param node_type string
---@return TSNode|nil
function M.child_of_type(node, node_type)
	for child in node:iter_children() do
		if child:type() == node_type then
			return child
		end
	end

	return nil
end

return M
