local config = require("specforge.config")

local M = {}

---@class SpecforgeProject
---@field root string
---@field config SpecforgeConfig
---@field config_source? string
---@field config_error? string
---@field files? string[]

---@param start_path? string
---@param markers? string[]
---@return string
function M.find_root(start_path, markers)
	local path = start_path
	if not path or path == "" then
		local buf_name = vim.api.nvim_buf_get_name(0)
		if buf_name ~= "" then
			path = vim.fs.dirname(buf_name)
		else
			path = vim.fn.getcwd()
		end
	elseif vim.fn.isdirectory(path) == 0 then
		path = vim.fs.dirname(path)
	end

	markers = markers or config.get_user_config().project_root_markers
	local found = vim.fs.find(markers, {
		upward = true,
		path = path,
	})[1]

	if found then
		local root_dir = vim.fs.normalize(vim.fn.fnamemodify(vim.fs.dirname(found), ":p"))
		if #root_dir > 1 and root_dir:sub(-1) == "/" then
			root_dir = root_dir:sub(1, -2)
		end
		return root_dir
	end
	local cwd = vim.fs.normalize(vim.fn.getcwd())
	if #cwd > 1 and cwd:sub(-1) == "/" then
		cwd = cwd:sub(1, -2)
	end
	return cwd
end

---@param root string
---@param extension? string
---@param excludes? string[]
---@return string[]
function M.list_files(root, extension, excludes)
	local results = {}
	local ignore_dirs = {
		[".git"] = true,
		[".idea"] = true,
		[".vscode"] = true,
	}

	for _, dir in ipairs(excludes or {}) do
		ignore_dirs[dir] = true
	end
	local function scan(dir)
		local handle = vim.uv.fs_scandir(dir)
		if not handle then
			return
		end
		while true do
			local name, entry_type = vim.uv.fs_scandir_next(handle)
			if not name then
				break
			end
			if entry_type == "directory" then
				if not ignore_dirs[name] then
					scan(dir .. "/" .. name)
				end
			elseif entry_type == "file" then
				if not extension or name:sub(-#extension) == extension then
					table.insert(results, dir .. "/" .. name)
				end
			end
		end
	end

	scan(root)
	table.sort(results)
	return results
end

---@param start_path? string
---@param opts? { overrides?: table }
---@return SpecforgeProject
--Load default Specforge configuration.
--Find `.specforge.json` and load project-level configuration.
--Apply user-provided overrides.
--Merge everything into the final configuration.
function M.detect(start_path, opts)
	local root = M.find_root(start_path)
	local cfg, source, config_error = config.resolve(root, opts)
	return {
		root = root,
		config = cfg,
		config_source = source,
		config_error = config_error,
	}
end

return M
