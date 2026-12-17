local endpoint_mod = require("specforge.core.endpoint")
local config_mod = require("specforge.config")

local M = {}

---@param s string
---@return string
local function title_case(s)
  return (s:gsub("^%l", string.upper))
end

---Infer a tag name from route prefix/path and configured project tags.
---@param route SpecforgeRouteInfo|nil
---@param fn_info SpecforgeFunctionInfo
---@param cfg SpecforgeConfig
---@return string[]|nil, SpecforgeSource|nil, number|nil
local function infer_tags(route, fn_info, cfg)
  local candidates = {}
  if route and route.group_prefix then
    for seg in route.group_prefix:gmatch("[^/]+") do
      if not seg:match("^v%d+$") and seg ~= "api" and not seg:match("^[:{]") then
        table.insert(candidates, seg)
      end
    end
  elseif route and route.path then
    for seg in route.path:gmatch("[^/]+") do
      if not seg:match("^v%d+$") and seg ~= "api" and not seg:match("^[:{]") then
        table.insert(candidates, seg)
        break
      end
    end
  end

  if #candidates > 0 then
    local seg = candidates[#candidates]
    if cfg and cfg.tags then
      for k, _ in pairs(cfg.tags) do
        if k:lower() == seg:lower() then
          return { k }, "config", 0.9
        end
      end
    end
    return { title_case(seg) }, "framework", 0.75
  end

  if fn_info.receiver and fn_info.receiver ~= "" then
    local cleaned = fn_info.receiver:gsub("Handler$", ""):gsub("Controller$", "")
    if cleaned ~= "" then
      return { title_case(cleaned) }, "ast", 0.6
    end
  end

  return nil, nil, nil
end

---@param opts { fn_info: SpecforgeFunctionInfo, route?: SpecforgeRouteInfo, project: SpecforgeProject, lang_adapter: SpecforgeLanguageAdapter, fw_adapter: SpecforgeFrameworkAdapter, gen_adapter?: SpecforgeGeneratorAdapter, mode?: "generate"|"update"|"validate"|"discover" }
---@return SpecforgeEndpoint
function M.build_endpoint(opts)
  local fn_info = opts.fn_info
  local route = opts.route
  local proj = opts.project
  local cfg = proj.config or {}
  local defaults = cfg.defaults or {}
  local mode = opts.mode or "generate"

  local ep = endpoint_mod.new({
    metadata = {
      language = opts.lang_adapter.name,
      framework = opts.fw_adapter.name,
      generator = opts.gen_adapter and opts.gen_adapter.name or "",
      handler = fn_info.name,
      receiver = fn_info.receiver,
      package = fn_info.package,
      file = fn_info.file,
      start_line = fn_info.start_line,
      end_line = fn_info.end_line,
      route_file = route and route.file or nil,
      route_line = route and route.line or nil,
      middlewares = route and route.middlewares or {},
    },
  })

  -- 1. Route metadata
  if route then
    ep.method = endpoint_mod.inferred(route.method, "framework", 0.95, route.file .. ":" .. route.line)
    ep.path = endpoint_mod.inferred(route.path, "framework", 0.95, route.file .. ":" .. route.line)
    ep.raw_path = route.raw_path

    for _, pname in ipairs(endpoint_mod.extract_path_params(route.path)) do
      endpoint_mod.upsert_parameter(ep, {
        name = pname,
        location = "path",
        type = "string",
        required = true,
        source = "framework",
        confidence = 0.95,
      })
    end

    -- Middleware -> Security
    local mw_map = defaults.middleware_security or {}
    local seen_sec = {}
    for _, mw in ipairs(route.middlewares or {}) do
      for pattern, sec_name in pairs(mw_map) do
        if mw:lower():find(pattern:lower(), 1, true) and not seen_sec[sec_name] then
          seen_sec[sec_name] = true
          table.insert(ep.security, {
            name = sec_name,
            source = "framework",
            confidence = 0.85,
          })
        end
      end
    end
  end

  -- 2. Handler analysis
  local analysis = opts.fw_adapter.analyze_handler(fn_info, proj, opts.lang_adapter)
  for _, p in ipairs(analysis.parameters or {}) do
    endpoint_mod.upsert_parameter(ep, p)
  end
  if analysis.request_body then
    ep.request_body = endpoint_mod.inferred(analysis.request_body, "ast", 0.9, "request binding detected")
  end
  for _, r in ipairs(analysis.responses or {}) do
    endpoint_mod.upsert_response(ep, r)
  end
  if analysis.accept and #analysis.accept > 0 then
    ep.accept = endpoint_mod.inferred(analysis.accept, "ast", 0.9, "inferred from request binding")
  end
  if analysis.produce and #analysis.produce > 0 then
    ep.produce = endpoint_mod.inferred(analysis.produce, "ast", 0.9, "inferred from response call")
  end

  -- 3. Tags inference
  local tag_vals, tag_src, tag_conf = infer_tags(route, fn_info, cfg)
  if tag_vals then
    ep.tags = endpoint_mod.inferred(tag_vals, tag_src, tag_conf, "inferred from route/receiver")
  end

  -- 4. Project defaults
  if not endpoint_mod.has_value(ep.accept) and defaults.accept then
    local val = type(defaults.accept) == "table" and defaults.accept or { defaults.accept }
    ep.accept = endpoint_mod.inferred(val, "config", 1.0, "project default")
  end
  if not endpoint_mod.has_value(ep.produce) and defaults.produce then
    local val = type(defaults.produce) == "table" and defaults.produce or { defaults.produce }
    ep.produce = endpoint_mod.inferred(val, "config", 1.0, "project default")
  end

  for _, err_spec in ipairs(defaults.errors or {}) do
    if err_spec.code then
      endpoint_mod.upsert_response(ep, {
        status_code = err_spec.code,
        type_name = err_spec.type,
        kind = err_spec.kind or "object",
        description = err_spec.description,
        source = "config",
        confidence = 0.9,
      })
    end
  end

  if #ep.security == 0 and defaults.security then
    for _, sec in ipairs(defaults.security) do
      local sec_name = type(sec) == "string" and sec or sec.name
      if sec_name then
        table.insert(ep.security, {
          name = sec_name,
          scopes = type(sec) == "table" and sec.scopes or nil,
          source = "config",
          confidence = 0.95,
        })
      end
    end
  end

  -- 5. Per-endpoint overrides from config
  local override = config_mod.get_endpoint_override(cfg, ep.id, ep.method.value, ep.path.value)
  if override then
    if override.summary then
      ep.summary = endpoint_mod.inferred(override.summary, "config", 1.0, "endpoint config")
    end
    if override.description then
      ep.description = endpoint_mod.inferred(override.description, "config", 1.0, "endpoint config")
    end
    if override.tags then
      ep.tags = endpoint_mod.inferred(override.tags, "config", 1.0, "endpoint config")
    end
    if override.responses then
      for _, resp in ipairs(override.responses) do
        endpoint_mod.upsert_response(ep, {
          status_code = resp.code or resp.status_code,
          type_name = resp.type or resp.type_name,
          kind = resp.kind or "object",
          description = resp.description,
          source = "config",
          confidence = 1.0,
        })
      end
    end
  end

  -- 6. Existing documentation parsing & merge
  if opts.gen_adapter and fn_info.existing_doc_lines then
    local parsed = opts.gen_adapter.parse_existing(fn_info.existing_doc_lines)
    ep.existing_doc = parsed
    if parsed and mode == "update" then
      local prefer_code = true
      if parsed.summary then
        ep.summary = endpoint_mod.merge_field(
          ep.summary,
          endpoint_mod.inferred(parsed.summary, "existing_doc", 1.0, "existing doc")
        )
      end
      if parsed.description then
        ep.description = endpoint_mod.merge_field(
          ep.description,
          endpoint_mod.inferred(parsed.description, "existing_doc", 1.0, "existing doc")
        )
      end
      if parsed.tags and #parsed.tags > 0 then
        ep.tags = endpoint_mod.merge_field(
          ep.tags,
          endpoint_mod.inferred(parsed.tags, "existing_doc", 1.0, "existing doc")
        )
      end
      if parsed.accept and #parsed.accept > 0 then
        ep.accept = endpoint_mod.merge_field(
          ep.accept,
          endpoint_mod.inferred(parsed.accept, "existing_doc", 1.0, "existing doc")
        )
      end
      if parsed.produce and #parsed.produce > 0 then
        ep.produce = endpoint_mod.merge_field(
          ep.produce,
          endpoint_mod.inferred(parsed.produce, "existing_doc", 1.0, "existing doc")
        )
      end
      if parsed.method then
        ep.method = endpoint_mod.merge_field(
          endpoint_mod.inferred(parsed.method, "existing_doc", 1.0),
          ep.method,
          { prefer_code = prefer_code }
        )
      end
      if parsed.path then
        ep.path = endpoint_mod.merge_field(
          endpoint_mod.inferred(endpoint_mod.normalize_path(parsed.path), "existing_doc", 1.0),
          ep.path,
          { prefer_code = prefer_code }
        )
      end
      for _, p in ipairs(parsed.parameters or {}) do
        if p.location == "body" then
          if not endpoint_mod.has_value(ep.request_body) then
            ep.request_body = endpoint_mod.inferred({
              type_name = p.type,
              content_type = "application/json",
              required = p.required,
              description = p.description,
            }, "existing_doc", 1.0, "existing doc")
          elseif p.description and (not ep.request_body.value.description or ep.request_body.value.description == "") then
            ep.request_body.value.description = p.description
          end
        else
          endpoint_mod.upsert_parameter(ep, {
            name = p.name,
            location = p.location,
            type = p.type,
            required = p.required,
            description = p.description,
            source = "existing_doc",
            confidence = 1.0,
          })
        end
      end
      for _, r in ipairs(parsed.responses or {}) do
        endpoint_mod.upsert_response(ep, {
          status_code = r.status_code,
          type_name = r.type_name,
          kind = r.kind or "object",
          description = r.description,
          source = "existing_doc",
          confidence = 1.0,
        })
      end
      if parsed.security and #parsed.security > 0 and #ep.security == 0 then
        for _, sec in ipairs(parsed.security) do
          table.insert(ep.security, {
            name = sec.name,
            scopes = sec.scopes,
            source = "existing_doc",
            confidence = 1.0,
          })
        end
      end
    end
  end

  return ep
end

return M
