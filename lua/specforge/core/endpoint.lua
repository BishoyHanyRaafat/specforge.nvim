local M = {}

---@alias SpecforgeSource
---| "user"
---| "existing_doc"
---| "config"
---| "lsp"
---| "framework"
---| "ast"
---| "unknown"

---@class SpecforgeInferredValue
---@field value any|nil
---@field source SpecforgeSource
---@field confidence number
---@field reason? string

---@class SpecforgeParameter
---@field name string
---@field location "path"|"query"|"header"|"cookie"|"formData"
---@field type string
---@field required boolean
---@field description? string
---@field default? string
---@field source SpecforgeSource
---@field confidence number

---@class SpecforgeRequestBody
---@field type_name string
---@field content_type string
---@field required boolean
---@field description? string
---@field binding_kind? string

---@class SpecforgeResponse
---@field status_code integer
---@field type_name? string
---@field kind "object"|"array"|"string"|"empty"
---@field description? string
---@field source SpecforgeSource
---@field confidence number

---@class SpecforgeSecurityRequirement
---@field name string
---@field scopes? string[]
---@field source SpecforgeSource
---@field confidence number

---@class SpecforgeEndpointMetadata
---@field language string
---@field framework string
---@field generator string
---@field handler string
---@field receiver? string
---@field package? string
---@field file string
---@field start_line integer
---@field end_line integer
---@field route_file? string
---@field route_line? integer
---@field middlewares? string[]

---@class SpecforgeEndpoint
---@field id string
---@field name SpecforgeInferredValue
---@field method SpecforgeInferredValue
---@field path SpecforgeInferredValue
---@field raw_path? string
---@field summary SpecforgeInferredValue
---@field description SpecforgeInferredValue
---@field tags SpecforgeInferredValue
---@field accept SpecforgeInferredValue
---@field produce SpecforgeInferredValue
---@field parameters SpecforgeParameter[]
---@field request_body SpecforgeInferredValue
---@field responses SpecforgeResponse[]
---@field security SpecforgeSecurityRequirement[]
---@field existing_doc? table
---@field metadata SpecforgeEndpointMetadata

local SOURCE_PRIORITY = {
  user = 6,
  existing_doc = 5,
  config = 4,
  lsp = 3,
  framework = 2,
  ast = 1,
  unknown = 0,
}

---@param value any
---@param source? SpecforgeSource
---@param confidence? number
---@param reason? string
---@return SpecforgeInferredValue
function M.inferred(value, source, confidence, reason)
  if value == nil then
    return M.unknown(reason)
  end
  return {
    value = value,
    source = source or "ast",
    confidence = confidence or 0.5,
    reason = reason,
  }
end

---@param reason? string
---@return SpecforgeInferredValue
function M.unknown(reason)
  return {
    value = nil,
    source = "unknown",
    confidence = 0,
    reason = reason,
  }
end

---@param field SpecforgeInferredValue|nil
---@return boolean
function M.has_value(field)
  if not field or field.value == nil then
    return false
  end
  if type(field.value) == "string" and field.value == "" then
    return false
  end
  if type(field.value) == "table" and vim.tbl_isempty(field.value) then
    return false
  end
  return true
end

---@param current SpecforgeInferredValue|nil
---@param candidate SpecforgeInferredValue|nil
---@param opts? { prefer_code?: boolean }
---@return SpecforgeInferredValue
function M.merge_field(current, candidate, opts)
  opts = opts or {}
  if not M.has_value(candidate) then
    return current or M.unknown()
  end
  if not M.has_value(current) then
    return candidate --[[@as SpecforgeInferredValue]]
  end

  local cur_prio = SOURCE_PRIORITY[current.source] or 0
  local cand_prio = SOURCE_PRIORITY[candidate.source] or 0

  if opts.prefer_code then
    local code_sources = { ast = true, lsp = true, framework = true }
    if code_sources[candidate.source] and current.source == "existing_doc" then
      return candidate --[[@as SpecforgeInferredValue]]
    end
  end

  if cand_prio > cur_prio then
    return candidate --[[@as SpecforgeInferredValue]]
  elseif cand_prio == cur_prio and (candidate.confidence or 0) > (current.confidence or 0) then
    return candidate --[[@as SpecforgeInferredValue]]
  end

  return current --[[@as SpecforgeInferredValue]]
end

---Convert framework route syntax (e.g. /posts/:id/*rest) to canonical OpenAPI path (/posts/{id}/{rest}).
---@param path string|nil
---@return string|nil
function M.normalize_path(path)
  if not path or path == "" then
    return path
  end
  local normalized = path:gsub(":([%w_]+)", "{%1}")
  normalized = normalized:gsub("%*([%w_]+)", "{%1}")
  normalized = normalized:gsub("//+", "/")
  if #normalized > 1 and normalized:sub(-1) == "/" then
    normalized = normalized:sub(1, -2)
  end
  if normalized:sub(1, 1) ~= "/" then
    normalized = "/" .. normalized
  end
  return normalized
end

---Extract path parameter names from a canonical or Gin path.
---@param path string|nil
---@return string[]
function M.extract_path_params(path)
  local params = {}
  local seen = {}
  if not path then
    return params
  end
  local canonical = M.normalize_path(path) or ""
  for name in canonical:gmatch("{([%w_]+)}") do
    if not seen[name] then
      seen[name] = true
      table.insert(params, name)
    end
  end
  return params
end

---@param attrs? table
---@return SpecforgeEndpoint
function M.new(attrs)
  attrs = attrs or {}
  local meta = attrs.metadata or {}
  local handler = meta.handler or ""
  local receiver = meta.receiver
  local id = attrs.id
  if not id then
    id = receiver and receiver ~= "" and (receiver .. "." .. handler) or handler
  end

  return {
    id = id,
    name = attrs.name or (handler ~= "" and M.inferred(handler, "ast", 1.0, "handler declaration") or M.unknown()),
    method = attrs.method or M.unknown("no route registration discovered"),
    path = attrs.path or M.unknown("no route registration discovered"),
    raw_path = attrs.raw_path,
    summary = attrs.summary or M.unknown("not inferred"),
    description = attrs.description or M.unknown("not inferred"),
    tags = attrs.tags or M.unknown("not inferred"),
    accept = attrs.accept or M.unknown("not inferred"),
    produce = attrs.produce or M.unknown("not inferred"),
    parameters = attrs.parameters or {},
    request_body = attrs.request_body or M.unknown("no request binding detected"),
    responses = attrs.responses or {},
    security = attrs.security or {},
    existing_doc = attrs.existing_doc,
    metadata = {
      language = meta.language or "",
      framework = meta.framework or "",
      generator = meta.generator or "",
      handler = handler,
      receiver = receiver,
      package = meta.package,
      file = meta.file or "",
      start_line = meta.start_line or 1,
      end_line = meta.end_line or 1,
      route_file = meta.route_file,
      route_line = meta.route_line,
      middlewares = meta.middlewares or {},
    },
  }
end

---Add or merge a parameter by (name, location).
---@param endpoint SpecforgeEndpoint
---@param param SpecforgeParameter
function M.upsert_parameter(endpoint, param)
  for i, existing in ipairs(endpoint.parameters) do
    if existing.name == param.name and existing.location == param.location then
      local cur_prio = SOURCE_PRIORITY[existing.source] or 0
      local new_prio = SOURCE_PRIORITY[param.source] or 0
      if new_prio >= cur_prio then
        endpoint.parameters[i] = {
          name = param.name,
          location = param.location,
          type = param.type or existing.type,
          required = param.required ~= nil and param.required or existing.required,
          description = param.description or existing.description,
          default = param.default or existing.default,
          source = param.source or existing.source,
          confidence = param.confidence or existing.confidence,
        }
      elseif not existing.description and param.description then
        existing.description = param.description
      end
      return
    end
  end
  table.insert(endpoint.parameters, param)
end

---Add or merge a response by status_code.
---@param endpoint SpecforgeEndpoint
---@param resp SpecforgeResponse
function M.upsert_response(endpoint, resp)
  for i, existing in ipairs(endpoint.responses) do
    if existing.status_code == resp.status_code then
      local cur_prio = SOURCE_PRIORITY[existing.source] or 0
      local new_prio = SOURCE_PRIORITY[resp.source] or 0
      if new_prio > cur_prio or (new_prio == cur_prio and (resp.confidence or 0) > (existing.confidence or 0)) then
        endpoint.responses[i] = {
          status_code = resp.status_code,
          type_name = resp.type_name or existing.type_name,
          kind = resp.kind or existing.kind,
          description = resp.description or existing.description,
          source = resp.source or existing.source,
          confidence = resp.confidence or existing.confidence,
        }
      elseif (not existing.type_name or existing.type_name == "") and resp.type_name then
        existing.type_name = resp.type_name
      end
      return
    end
  end
  table.insert(endpoint.responses, resp)
  table.sort(endpoint.responses, function(a, b)
    return a.status_code < b.status_code
  end)
end

---Identify fields that could not be reliably inferred and benefit from user input.
---@param endpoint SpecforgeEndpoint
---@return table[]
function M.missing_fields(endpoint)
  local missing = {}
  if not M.has_value(endpoint.method) then
    table.insert(missing, { key = "method", label = "HTTP Method", required = true })
  end
  if not M.has_value(endpoint.path) then
    table.insert(missing, { key = "path", label = "Route Path", required = true })
  end
  if not M.has_value(endpoint.summary) then
    table.insert(missing, { key = "summary", label = "Summary", required = false })
  end

  local has_success = false
  for _, resp in ipairs(endpoint.responses) do
    if resp.status_code >= 200 and resp.status_code < 300 then
      has_success = true
      if resp.kind ~= "empty" and (not resp.type_name or resp.type_name == "") then
        table.insert(missing, {
          key = "success_type",
          label = string.format("Success Response Type (%d)", resp.status_code),
          status_code = resp.status_code,
          required = false,
        })
      end
      break
    end
  end

  if not has_success then
    table.insert(missing, { key = "success_response", label = "Success Response (e.g. 200 Type)", required = false })
  end

  return missing
end

return M
