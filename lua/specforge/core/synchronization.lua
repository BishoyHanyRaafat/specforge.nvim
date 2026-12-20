local M = {}

---Insert or replace documentation comment lines above `fn_info.start_line` in buffer.
---@param bufnr integer
---@param fn_info SpecforgeFunctionInfo
---@param doc_lines string[]
---@return integer start_line, integer end_line
function M.apply_to_buffer(bufnr, fn_info, doc_lines)
	local start_idx = fn_info.start_line - 1
	local end_idx = fn_info.start_line - 1
	local doc_start = fn_info.existing_doc_start
	local doc_end = fn_info.existing_doc_end
	if doc_start ~= nil and doc_end ~= nil then
		start_idx = doc_start - 1
		end_idx = doc_end
	else
		start_idx = fn_info.start_line - 1
		end_idx = start_idx
	end

	vim.api.nvim_buf_set_lines(bufnr, start_idx, end_idx, false, doc_lines)
	return start_idx + 1, start_idx + #doc_lines
end

return M
