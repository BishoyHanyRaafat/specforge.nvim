local M = {}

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
---@field allow_untrusted_lua boolean

local DEFAULTS = {
  language = nil,
  framework = nil,
  generator = nil,
  defaults = {
    accept = "json",
    produce = "json",
    security = {},
    errors = {},
    response_helpers = {},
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
    generate = "<leader>sg",
    update = "<leader>su",
    validate = "<leader>sv",
    discover = "<leader>sd",
  },
  project_root_markers = { ".specforge.lua", ".specforge.json", "go.mod", ".git" },
  allow_untrusted_lua = false,
}

---@type SpecforgeConfig
local user_config = vim.deepcopy(DEFAULTS)

---@param lua_source string
---@param filepath string
---@return table|nil, string|nil
local function eval_sandboxed_lua(lua_source, filepath)
  local loader = loadstring or load
  local chunk, load_err = loader(lua_source, "@" .. filepath)
  if not chunk then
    return nil, load_err
  end

  local env = {
    ipairs = ipairs,
    pairs = pairs,
    next = next,
    tostring = tostring,
    tonumber = tonumber,
    type = type,
    string = { format = string.format, lower = string.lower, upper = string.upper },
    table = { insert = table.insert, concat = table.concat },
  }
  if setfenv then
    setfenv(chunk, env)
  end

  local ok, result = pcall(chunk)
  if not ok then
    return nil, tostring(result)
  end
  if type(result) ~= "table" then
    return nil, string.format("%s must return a table", filepath)
  end
  return result, nil
end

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
---@param opts? { trust_project_config?: boolean }
---@return table|nil, string|nil
function M.load_project_config(project_root, opts)
  opts = opts or {}
  if not project_root or project_root == "" then
    return nil, nil
  end

  local lua_path = project_root .. "/.specforge.lua"
  if vim.fn.filereadable(lua_path) == 1 then
    local content = nil
    if opts.trust_project_config or user_config.allow_untrusted_lua then
      content = read_file_text(lua_path)
    else
      local ok_sec, sec_content = pcall(vim.secure.read, lua_path)
      if ok_sec then
        content = sec_content
      end
    end
    if content then
      local tbl, err = eval_sandboxed_lua(content, lua_path)
      if not tbl then
        return nil, "Failed to load .specforge.lua: " .. tostring(err)
      end
      return tbl, lua_path
    else
      return nil, ".specforge.lua exists but is not trusted (run :trust or use .specforge.json)"
    end
  end

  local json_path = project_root .. "/.specforge.json"
  if vim.fn.filereadable(json_path) == 1 then
    local content = read_file_text(json_path)
    if content then
      local ok, decoded = pcall(vim.json.decode, content)
      if ok and type(decoded) == "table" then
        return decoded, json_path
      end
      return nil, "Failed to parse .specforge.json"
    end
  end

  return nil, nil
end

---@param opts? table
function M.setup(opts)
  user_config = vim.tbl_deep_extend("force", vim.deepcopy(DEFAULTS), opts or {})
end

---@return SpecforgeConfig
function M.get_user_config()
  return vim.deepcopy(user_config)
end

---@param project_root? string
---@param opts? { trust_project_config?: boolean, overrides?: table }
---@return SpecforgeConfig, string|nil
function M.resolve(project_root, opts)
  opts = opts or {}
  local resolved = vim.deepcopy(user_config)
  local project_cfg, source_or_err = M.load_project_config(project_root, opts)
  if project_cfg then
    resolved = vim.tbl_deep_extend("force", resolved, project_cfg)
  end
  if opts.overrides then
    resolved = vim.tbl_deep_extend("force", resolved, opts.overrides)
  end
  return resolved, source_or_err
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
