local M = {}

---@class SpecforgeFunctionInfo
---@field name string
---@field receiver? string
---@field package? string
---@field file string
---@field start_line integer
---@field end_line integer
---@field params { name: string, type: string }[]
---@field returns string[]
---@field body_text string
---@field existing_doc_start? integer
---@field existing_doc_end? integer
---@field existing_doc_lines? string[]

---@class SpecforgeTypeField
---@field name string
---@field type string
---@field tags? table<string, string>

---@class SpecforgeTypeInfo
---@field name string
---@field package? string
---@field kind "struct"|"alias"|"primitive"|"interface"
---@field fields? SpecforgeTypeField[]
---@field file? string
---@field line? integer

---@class SpecforgeRouteInfo
---@field method string
---@field path string
---@field raw_path string
---@field handler_name string
---@field receiver_hint? string
---@field handler_expr string
---@field file string
---@field line integer
---@field middlewares string[]
---@field group_prefix? string

---@class SpecforgeHandlerAnalysis
---@field is_handler boolean
---@field parameters SpecforgeParameter[]
---@field request_body? SpecforgeRequestBody
---@field responses SpecforgeResponse[]
---@field tags? string[]
---@field accept? string[]
---@field produce? string[]
---@field security? SpecforgeSecurityRequirement[]
---@field middlewares? string[]

---@class SpecforgeLanguageAdapter
---@field name string
---@field supports fun(ctx: table): boolean
---@field get_current_function fun(ctx: table): SpecforgeFunctionInfo|nil
---@field list_functions fun(project_root: string, opts?: table): SpecforgeFunctionInfo[]
---@field get_type_info fun(project_root: string, type_name: string, context_file?: string): SpecforgeTypeInfo|nil

---@class SpecforgeFrameworkAdapter
---@field name string
---@field language string
---@field supports fun(ctx: table, project: table): boolean
---@field discover_routes fun(project: table, lang_adapter: SpecforgeLanguageAdapter): SpecforgeRouteInfo[]
---@field analyze_handler fun(fn_info: SpecforgeFunctionInfo, project: table, lang_adapter: SpecforgeLanguageAdapter): SpecforgeHandlerAnalysis

---@class SpecforgeGeneratorAdapter
---@field name string
---@field languages string[]
---@field parse_existing fun(lines: string[]): table|nil
---@field generate fun(endpoint: SpecforgeEndpoint, config: table): string[]
---@field update fun(endpoint: SpecforgeEndpoint, existing_lines: string[], config: table): string[]
---@field validate fun(endpoint: SpecforgeEndpoint, existing_lines: string[], lang_adapter: SpecforgeLanguageAdapter, project: table): table[]

local registry = {
  languages = {},
  frameworks = {},
  generators = {},
}

---@param adapter table
---@param kind string
---@param required_fields string[]
---@param required_methods string[]
local function assert_contract(adapter, kind, required_fields, required_methods)
  if type(adapter) ~= "table" then
    error(string.format("specforge: %s adapter must be a table", kind))
  end
  for _, field in ipairs(required_fields) do
    if adapter[field] == nil then
      error(string.format("specforge: %s adapter missing required field '%s'", kind, field))
    end
  end
  for _, method in ipairs(required_methods) do
    if type(adapter[method]) ~= "function" then
      error(string.format("specforge: %s adapter missing required method '%s'", kind, method))
    end
  end
end

---@param adapter SpecforgeLanguageAdapter
function M.register_language(adapter)
  assert_contract(adapter, "language", { "name" }, {
    "supports",
    "get_current_function",
    "list_functions",
    "get_type_info",
  })
  registry.languages[adapter.name] = adapter
end

---@param adapter SpecforgeFrameworkAdapter
function M.register_framework(adapter)
  assert_contract(adapter, "framework", { "name", "language" }, {
    "supports",
    "discover_routes",
    "analyze_handler",
  })
  registry.frameworks[adapter.name] = adapter
end

---@param adapter SpecforgeGeneratorAdapter
function M.register_generator(adapter)
  assert_contract(adapter, "generator", { "name", "languages" }, {
    "parse_existing",
    "generate",
    "update",
    "validate",
  })
  registry.generators[adapter.name] = adapter
end

---@param name string
---@return SpecforgeLanguageAdapter|nil
function M.get_language(name)
  return registry.languages[name]
end

---@param name string
---@return SpecforgeFrameworkAdapter|nil
function M.get_framework(name)
  return registry.frameworks[name]
end

---@param name string
---@return SpecforgeGeneratorAdapter|nil
function M.get_generator(name)
  return registry.generators[name]
end

function M.list_registered()
  return {
    languages = vim.tbl_keys(registry.languages),
    frameworks = vim.tbl_keys(registry.frameworks),
    generators = vim.tbl_keys(registry.generators),
  }
end

function M.reset()
  registry.languages = {}
  registry.frameworks = {}
  registry.generators = {}
end

return M
