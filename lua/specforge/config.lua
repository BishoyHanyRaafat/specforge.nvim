local M = {}

---@class SpecforgeResponseConfig
---@field code? integer HTTP status code.
---@field type? string Response type name.
---@field kind? string Response shape such as object, array, string, or empty.
---@field description? string Response description.

---@class SpecforgeSecurityConfig
---@field name string Security scheme name.
---@field scopes? string[] OAuth scopes.

---@class SpecforgeDefaultsConfig
---@field accept? string|string[] Fallback request media types.
---@field produce? string|string[] Fallback response media types.
---@field security? (string|SpecforgeSecurityConfig)[] Project-wide security requirements.
---@field errors? SpecforgeResponseConfig[] Responses added to every endpoint.
---@field middleware_security? table<string, string> Maps detected middleware names to security schemes.

---@class SpecforgeEndpointConfig
---@field summary? string Endpoint summary.
---@field description? string Endpoint description.
---@field tags? string[] Endpoint tags.
---@field responses? SpecforgeResponseConfig[] Endpoint response overrides.

---@class SpecforgeUIConfig
---@field confirm? boolean Preview generated documentation before applying it.
---@field border? string NUI border style.
---@field max_width? integer Maximum popup width in cells.
---@field max_height? integer Maximum popup height in rows.

---@class SpecforgeKeymapConfig
---@field enabled? boolean Register Specforge default or overridden mappings.
---@field generate? string Generate documentation mapping.
---@field update? string Update documentation mapping.
---@field validate? string Validate documentation mapping.
---@field discover? string Discover endpoints mapping.
---@field preview? string Preview mapping.
---@field clear? string Clear mapping.

---@class SpecforgeSetupOptions
---@field language? string Language adapter name.
---@field framework? string Framework adapter name.
---@field generator? string Documentation generator name.
---@field defaults? SpecforgeDefaultsConfig Project-wide fallback values.
---@field tags? table<string, string> Canonical tag names and optional notes.
---@field endpoints? table<string, SpecforgeEndpointConfig> Per-endpoint overrides.
---@field ui? SpecforgeUIConfig Preview and popup options.
---@field keymaps? SpecforgeKeymapConfig User-facing keymap options.
---@field project_root_markers? string[] Files and directories used to detect project roots.

---@class SpecforgeConfig
---@field language string|nil
---@field framework string|nil
---@field generator string|nil
---@field defaults table
---@field tags table<string, string>
---@field endpoints table<string, table>
---@field ui table
---@field keymaps table
---@field project_root_markers string[]

local DEFAULTS = {
	language = nil,
	framework = nil,
	generator = nil,
	defaults = {
		accept = "json",
		produce = "json",
		security = {},
		errors = {},
		middleware_security = {
			Auth = "BearerAuth",
			AuthRequired = "BearerAuth",
			JWT = "BearerAuth",
			JWTAuth = "BearerAuth",
			BearerAuth = "BearerAuth",
			RequireAuth = "BearerAuth",
			ApiKeyAuth = "ApiKeyAuth",
		},
	},
	tags = {},
	endpoints = {},
	ui = {
		confirm = true,
		border = "rounded",
		max_width = 92,
		max_height = 30,
	},
	keymaps = {
		enabled = false,
		generate = "<leader>spg",
		update = "<leader>spu",
		validate = "<leader>spv",
		discover = "<leader>spd",
		preview = "<leader>sp",
		clear = "<leader>sx",
	},
	project_root_markers = { ".specforge.json", "go.mod", "Cargo.toml", ".git" },
}

---@type SpecforgeConfig
local user_config = vim.deepcopy(DEFAULTS)

---@param filepath string
---@return string|nil
local function read_file_text(filepath)
	local fh = io.open(filepath, "r")
	if not fh then
		return nil
	end
	local text = fh:read("*a")
	fh:close()
	return text
end

---@param project_root string|nil
---@return table|nil, string|nil
function M.load_project_config(project_root)
	if not project_root or project_root == "" then
		return nil, nil
	end

	local json_path = project_root .. "/.specforge.json"
	if vim.fn.filereadable(json_path) == 1 then
		local content = read_file_text(json_path)
		if content then
			local ok, decoded = pcall(vim.json.decode, content)
			if ok and type(decoded) == "table" then
				return decoded, json_path
			end
			return nil, "Failed to parse .specforge.json: " .. tostring(decoded)
		end
		return nil, "Unable to read .specforge.json"
	end

	return nil, nil
end

---Set user-level options merged over Specforge defaults.
---@param opts? SpecforgeSetupOptions Partial setup configuration.
function M.setup(opts)
	user_config = vim.tbl_deep_extend("force", vim.deepcopy(DEFAULTS), opts or {})
end

---@return SpecforgeConfig
function M.get_user_config()
	return vim.deepcopy(user_config)
end

---@param project_root? string
---@param opts? { overrides?: table }
---@return SpecforgeConfig, string|nil source
---@return string|nil err
function M.resolve(project_root, opts)
	opts = opts or {}
	local resolved = vim.deepcopy(user_config)
	local project_cfg, source_or_err = M.load_project_config(project_root)
	local source, err
	if project_cfg then
		resolved = vim.tbl_deep_extend("force", resolved, project_cfg)
		source = source_or_err
	else
		err = source_or_err
	end
	if opts.overrides then
		resolved = vim.tbl_deep_extend("force", resolved, opts.overrides)
	end
	return resolved, source, err
end

---Resolve per-endpoint override config if present.
---@param cfg SpecforgeConfig
---@param endpoint_id string|nil
---@param method string|nil
---@param path string|nil
---@return table|nil
function M.get_endpoint_override(cfg, endpoint_id, method, path)
	if not cfg or not cfg.endpoints then
		return nil
	end
	if endpoint_id and cfg.endpoints[endpoint_id] then
		return cfg.endpoints[endpoint_id]
	end
	if method and path then
		local key = string.upper(method) .. " " .. path
		if cfg.endpoints[key] then
			return cfg.endpoints[key]
		end
	end
	return nil
end

return M
