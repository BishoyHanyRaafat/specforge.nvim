local project = require("specforge.project")
local source = require("specforge.adapters.common.source")
local lsp = require("specforge.adapters.common.lsp")

local M = {}

---List project files with an optional extension filter.
---@param root string Project root directory.
---@param extension? string Literal filename suffix such as `.go`.
---@return string[] files
---@return string|nil err
function M.files(root, extension)
	if type(root) ~= "string" or root == "" then
		return {}, "Project root is empty"
	end
	local ok, files = pcall(project.list_files, root, extension)
	if not ok then
		return {}, "Unable to scan project: " .. tostring(files)
	end
	return files, nil
end

function M.files(root, extension, opts)
	if type(root) ~= "string" or root == "" then
		return nil, "project root must be a non-empty string"
	end
	local ok, files = pcall(project.list_files, root, extension, opts and opts.excludes)
	if not ok then
		return nil, tostring(files)
	end
	return files
end

---@class SpecforgeCollectOptions<T>
---@field project_root string
---@field ext string
---@field skip_file? fun(path: string): boolean
---@field parse fun(src: SpecforgeLanguageSource): T[]|nil

---@class SpecforgeResolveOptions<T>
---@field project_root string
---@field ext string
---@field target string
---@field qualified? boolean
---@field context_file? string
---@field lsp_client? string
---@field skip_file? fun(path: string): boolean
---@field find fun(filepath: string, buffers: table<string, integer>): T|nil

---@generic T
---@param opts SpecforgeCollectOptions<T>
---@return T[]
function M.collect(opts)
	local buffers = source.loaded_buffers()
	local results = {}

	for _, filepath in ipairs(project.list_files(opts.project_root, opts.ext)) do
		local should_skip = opts.skip_file and opts.skip_file(filepath)

		if not should_skip then
			local src = source.open_source(filepath, {
				buffers = buffers,
			})

			if src then
				local items = opts.parse(src)

				if items then
					vim.list_extend(results, items)
				end
			end
		end
	end

	return results
end
---@param opts SpecforgeResolveOptions
---@param buffers table<string, integer>
---@return table|nil
local function resolve_from_context(opts, buffers, project_files)
	if opts.qualified or not opts.context_file or opts.context_file == "" then
		return nil
	end

	-- Always check the context file, even if it would normally be skipped.
	local result = opts.find(opts.context_file, buffers)

	if result then
		return result
	end

	local context_dir = vim.fs.dirname(opts.context_file)

	for _, filepath in ipairs(project_files()) do
		if vim.fs.dirname(filepath) == context_dir then
			if not opts.skip_file or not opts.skip_file(filepath) then
				result = opts.find(filepath, buffers)

				if result then
					return result
				end
			end
		end
	end

	return nil
end

---@param opts SpecforgeResolveOptions
---@param buffers table<string, integer>
---@return table|nil
local function resolve_from_lsp(opts, buffers)
	if not opts.lsp_client then
		return nil
	end

	local locations = lsp.symbol_locations(opts.lsp_client, opts.target)

	for _, location in ipairs(locations) do
		if not opts.skip_file or not opts.skip_file(location.file) then
			local result = opts.find(location.file, buffers)

			if result then
				return result
			end
		end
	end

	return nil
end

---@param opts SpecforgeResolveOptions
---@param buffers table<string, integer>
---@return table|nil
local function resolve_from_project(opts, buffers, project_files)
	for _, filepath in ipairs(project_files()) do
		if not opts.skip_file or not opts.skip_file(filepath) then
			local result = opts.find(filepath, buffers)

			if result then
				return result
			end
		end
	end

	return nil
end

---@generic T
---@param opts SpecforgeResolveOptions<T>
---@return T|nil
function M.resolve_type(opts)
	local buffers = source.loaded_buffers()

	-- Lazily enumerate files, and reuse the result across strategies.
	local files

	local function project_files()
		if not files then
			files = project.list_files(opts.project_root, opts.ext)
		end

		return files
	end

	local strategies = {
		resolve_from_context,
		resolve_from_lsp,
		resolve_from_project,
	}

	for _, strategy in ipairs(strategies) do
		local result = strategy(opts, buffers, project_files)

		if result then
			return result
		end
	end

	return nil
end

---@param parse_types fun(src: SpecforgeLanguageSource): SpecforgeTypeInfo[]|nil
---@param target string
---@param pkg_hint? string
---@return fun(filepath: string, buffers: table<string, integer>): SpecforgeTypeInfo|nil
function M.type_finder(parse_types, target, pkg_hint)
	return function(filepath, buffers)
		local src = source.open_source(filepath, {
			buffers = buffers,
		})

		if not src then
			return nil
		end

		local types = parse_types(src) or {}

		for _, item in ipairs(types) do
			if item.name == target and (not pkg_hint or item.pkg == pkg_hint) then
				return item
			end
		end

		return nil
	end
end

return M
