---@class SpecforgeLanguageSource
---@field file string
---@field lines string[]
---@field ts_source integer|string

local M = {}

---@param filepath string
---@return string|nil content
---@return string|nil err
function M.read_file(filepath)
	local file = io.open(filepath, "r")
	if not file then
		return nil, "Unable to read " .. filepath
	end

	local content = file:read("*a")
	local ok, close_err = file:close()
	if not ok then
		return nil, "Unable to close " .. filepath .. ": " .. tostring(close_err)
	end

	return content, nil
end

---@return table<string, integer>
function M.loaded_buffers()
	local buffers = {}

	for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
		if vim.api.nvim_buf_is_loaded(bufnr) then
			local name = vim.api.nvim_buf_get_name(bufnr)

			if name ~= "" then
				buffers[vim.fs.normalize(name)] = bufnr
			end
		end
	end

	return buffers
end

---@param filepath string
---@param opts { bufnr?: integer, buffers?: table<string, integer> }
---@return integer|nil
local function find_buffer(filepath, opts)
	local bufnr = opts.bufnr

	if not bufnr and opts.buffers then
		bufnr = opts.buffers[vim.fs.normalize(filepath)]
	end

	if not bufnr then
		return nil
	end

	if not vim.api.nvim_buf_is_valid(bufnr) then
		return nil
	end

	if not vim.api.nvim_buf_is_loaded(bufnr) then
		return nil
	end

	return bufnr
end

---@param filepath string|nil
---@param opts? { bufnr?: integer, lines?: string[], buffers?: table<string, integer> }
---@return SpecforgeLanguageSource|nil source
---@return string|nil err
function M.open_source(filepath, opts)
	opts = opts or {}
	filepath = filepath or ""

	local bufnr = find_buffer(filepath, opts)

	if bufnr then
		return {
			file = filepath,
			lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false),
			ts_source = bufnr,
		},
			nil
	end

	if opts.lines ~= nil then
		return {
			file = filepath,
			lines = opts.lines,
			ts_source = table.concat(opts.lines, "\n"),
		}, nil
	end

	if filepath == "" then
		return nil, "Source path is empty"
	end

	local content, err = M.read_file(filepath)
	if not content then
		return nil, err
	end

	return {
		file = filepath,
		lines = vim.split(content, "\n", { plain = true }),
		ts_source = content,
	}, nil
end

return M
