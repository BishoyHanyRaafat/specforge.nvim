local M = {}

local LSP_TIMEOUT_MS = 2000

---@class SpecforgeReference
---@field file string
---@field line integer
---@field character integer
---@field end_line integer
---@field end_character integer
---@field is_declaration? boolean
---@field client_id integer

---@class SpecforgeFindReferencesOptions
---@field bufnr? integer
---@field position? { line: integer, character: integer }
---@field client_name? string
---@field include_declaration? boolean
---@field timeout_ms? integer

---@param symbol_name string
---@param target string
---@return boolean
local function symbol_matches(symbol_name, target)
	if symbol_name == target then
		return true
	end
	return symbol_name:sub(-(#target + 1)) == "." .. target or symbol_name:sub(-(#target + 1)) == ":" .. target
end

---@param client_name string
---@param target string
---@return { file: string, line: integer }[]
function M.symbol_locations(client_name, target)
	local clients = vim.lsp.get_clients({ name = client_name })
	local client = clients[1]

	if not client then
		return {}
	end

	local bufnr = next(client.attached_buffers or {})

	local response = client:request_sync("workspace/symbol", { query = target }, LSP_TIMEOUT_MS, bufnr)

	if not response or response.err or type(response.result) ~= "table" then
		return {}
	end

	local locations = {}

	for _, symbol in ipairs(response.result) do
		local location = symbol.location

		if location and location.uri and symbol_matches(symbol.name or "", target) then
			table.insert(locations, {
				file = vim.uri_to_fname(location.uri),
				line = (location.range and location.range.start.line or 0) + 1,
			})
		end
	end

	return locations
end

---@param bufnr integer
---@return { line: integer, character: integer }|nil
local function current_position(bufnr)
	if vim.api.nvim_get_current_buf() == bufnr then
		local cursor = vim.api.nvim_win_get_cursor(0)

		return {
			line = cursor[1] - 1,
			character = cursor[2],
		}
	end

	local windows = vim.fn.win_findbuf(bufnr)
	local winid = windows[1]

	if not winid then
		return nil
	end

	local cursor = vim.api.nvim_win_get_cursor(winid)

	return {
		line = cursor[1] - 1,
		character = cursor[2],
	}
end

---@param a SpecforgeReference
---@param b SpecforgeReference
---@return boolean
local function reference_less(a, b)
	if a.file ~= b.file then
		return a.file < b.file
	end

	if a.line ~= b.line then
		return a.line < b.line
	end

	return a.character < b.character
end
---@param references table[] List of collected references.
---@param location lsp.Location Reference location returned by the LSP server.
---@param client_id integer LSP client ID that produced the reference.
---@return nil
local function add_reference(references, location, client_id)
	local range = location.range

	if not location.uri or not range then
		return
	end

	local file = vim.fs.normalize(vim.uri_to_fname(location.uri))
	local start = range.start
	local finish = range["end"]

	references[#references + 1] = {
		file = file,
		line = start.line + 1,
		character = start.character,
		end_line = finish.line + 1,
		end_character = finish.character,
		client_id = client_id,
	}
end

---@param opts? SpecforgeFindReferencesOptions
---@param callback fun(references: SpecforgeReference[], err?: string)
---@return integer[]|nil request_ids
function M.find_references(opts, callback)
	opts = opts or {}

	local bufnr = opts.bufnr or vim.api.nvim_get_current_buf()

	local clients = vim.lsp.get_clients({
		bufnr = bufnr,
		name = opts.client_name,
		method = "textDocument/references",
	})

	local client = clients[1]

	if not client then
		callback({}, "No LSP client supports textDocument/references")
		return nil
	end

	local position = opts.position or current_position(bufnr)

	if not position then
		callback({}, "Cannot determine cursor position for buffer")
		return nil
	end

	local params = {
		textDocument = {
			uri = vim.uri_from_bufnr(bufnr),
		},
		position = position,
		context = {
			includeDeclaration = opts.include_declaration ~= false,
		},
	}

	local ok, request_id = client:request("textDocument/references", params, function(err, result)
		if err then
			callback({}, err.message or tostring(err))
			return
		end

		local references = {}

		if type(result) == "table" then
			for _, location in ipairs(result) do
				add_reference(references, location, client.id)
			end
		end

		table.sort(references, reference_less)
		callback(references)
	end, bufnr)

	if not ok or not request_id then
		callback({}, "Failed to send request to " .. client.name)
		return nil
	end

	return request_id
end

return M
