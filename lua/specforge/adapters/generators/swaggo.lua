local endpoint_mod = require("specforge.core.endpoint")

local M = {
  name = "swaggo",
  languages = { "go" },
}

---@param s string
---@return string
local function trim(s)
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

---Convert canonical `/posts/{id}` to Swaggo's `{id}` syntax (identical!)
---@param path string|nil
---@return string|nil
local function to_swaggo_path(path)
  return endpoint_mod.normalize_path(path)
end

---@param lines string[]
---@return table|nil
function M.parse_existing(lines)
  if not lines or #lines == 0 then
    return nil
  end

  local parsed = {
    header_line = nil,
    summary = nil,
    description = nil,
    tags = {},
    accept = {},
    produce = {},
    parameters = {},
    responses = {},
    security = {},
    method = nil,
    path = nil,
    extra_lines = {},
    tag_counts = {},
    line_map = {},
  }

  local desc_lines = {}
  local in_description = false

  for idx, raw in ipairs(lines) do
    local body = raw:match("^%s*//%s?(.*)$") or ""
    local trimmed = trim(body)

    if idx == 1 and trimmed:match("godoc$") then
      parsed.header_line = trimmed
      in_description = false
    elseif trimmed:match("^@([%a]+)%s*(.*)$") then
      in_description = false
      local tag, rest = trimmed:match("^@([%a]+)%s*(.*)$")
      local ltag = tag:lower()
      parsed.tag_counts[ltag] = (parsed.tag_counts[ltag] or 0) + 1
      parsed.line_map[ltag] = parsed.line_map[ltag] or idx

      if ltag == "summary" then
        parsed.summary = trim(rest)
      elseif ltag == "description" then
        table.insert(desc_lines, trim(rest))
        in_description = true
      elseif ltag == "tags" then
        for t in rest:gmatch("[^,]+") do
          local ct = trim(t)
          if ct ~= "" then
            table.insert(parsed.tags, ct)
          end
        end
      elseif ltag == "accept" then
        for a in rest:gmatch("[^,]+") do
          local ca = trim(a)
          if ca ~= "" then
            table.insert(parsed.accept, ca)
          end
        end
      elseif ltag == "produce" then
        for p in rest:gmatch("[^,]+") do
          local cp = trim(p)
          if cp ~= "" then
            table.insert(parsed.produce, cp)
          end
        end
      elseif ltag == "param" then
        local name, loc, typ, req, desc = rest:match('^(%S+)%s+(%S+)%s+(%S+)%s+(%S+)%s*"(.-)"')
        if not name then
          name, loc, typ, req = rest:match("^(%S+)%s+(%S+)%s+(%S+)%s+(%S+)")
        end
        if name and loc and typ then
          table.insert(parsed.parameters, {
            name = name,
            location = loc,
            type = typ,
            required = (req == "true"),
            description = desc,
            relative_line = idx,
          })
        end
      elseif ltag == "success" or ltag == "failure" then
        local code_str, kind, typ, desc = rest:match('^(%d+)%s+{(%S+)}%s+(%S+)%s+"(.-)"')
        if not code_str then
          code_str, kind, typ = rest:match("^(%d+)%s+{(%S+)}%s+(%S+)")
        end
        if not code_str then
          code_str, kind = rest:match("^(%d+)%s+{(%S+)}")
        end
        if code_str then
          table.insert(parsed.responses, {
            status_code = tonumber(code_str),
            kind = kind or "object",
            type_name = typ,
            description = desc,
            is_failure = (ltag == "failure"),
            relative_line = idx,
          })
        end
      elseif ltag == "security" then
        local sec_name = rest:match("^(%S+)")
        if sec_name then
          table.insert(parsed.security, { name = sec_name })
        end
      elseif ltag == "router" then
        local rpath, rmethod = rest:match("^(%S+)%s+%[([%a]+)%]")
        if rpath and rmethod then
          parsed.path = rpath
          parsed.method = string.lower(rmethod)
        end
      else
        table.insert(parsed.extra_lines, trimmed)
      end
    elseif in_description and trimmed ~= "" then
      table.insert(desc_lines, trimmed)
    elseif trimmed ~= "" and not trimmed:match("^TODO:") then
      table.insert(parsed.extra_lines, trimmed)
    end
  end

  if #desc_lines > 0 then
    parsed.description = table.concat(desc_lines, "\n")
  end

  return parsed
end

---@param tag string
---@param value string
---@return string
local function format_tag(tag, value)
  local pad = math.max(1, 13 - #tag)
  return "// @" .. tag .. string.rep(" ", pad) .. value
end

---@param ep SpecforgeEndpoint
---@param cfg? table
---@return string[]
function M.generate(ep, cfg)
  local lines = {}
  local handler_name = (ep.name and ep.name.value) or ep.metadata.handler or "Handler"
  table.insert(lines, "// " .. handler_name .. " godoc")
  table.insert(lines, "//")

  if endpoint_mod.has_value(ep.summary) then
    table.insert(lines, format_tag("Summary", ep.summary.value))
  else
    table.insert(lines, format_tag("Summary", handler_name))
  end

  if endpoint_mod.has_value(ep.description) then
    local dlines = vim.split(ep.description.value, "\n", { plain = true })
    for i, dl in ipairs(dlines) do
      if i == 1 then
        table.insert(lines, format_tag("Description", dl))
      else
        table.insert(lines, "//              " .. dl)
      end
    end
  end

  if endpoint_mod.has_value(ep.tags) then
    table.insert(lines, format_tag("Tags", table.concat(ep.tags.value, ", ")))
  end

  if endpoint_mod.has_value(ep.accept) then
    table.insert(lines, format_tag("Accept", table.concat(ep.accept.value, ", ")))
  end

  if endpoint_mod.has_value(ep.produce) then
    table.insert(lines, format_tag("Produce", table.concat(ep.produce.value, ", ")))
  end

  -- Parameters: path/query/header first, then body
  local param_rows = {}
  for _, p in ipairs(ep.parameters or {}) do
    local desc = p.description or (p.name .. " parameter")
    table.insert(param_rows, {
      name = p.name,
      location = p.location,
      type = p.type or "string",
      required = p.required and "true" or "false",
      desc = string.format('"%s"', desc),
    })
  end

  if endpoint_mod.has_value(ep.request_body) then
    local rb = ep.request_body.value
    table.insert(param_rows, {
      name = "request",
      location = "body",
      type = rb.type_name,
      required = rb.required ~= false and "true" or "false",
      desc = string.format('"%s"', rb.description or "Request payload"),
    })
  end

  -- Align @Param columns cleanly
  local max_name, max_loc, max_type, max_req = 0, 0, 0, 0
  for _, row in ipairs(param_rows) do
    max_name = math.max(max_name, #row.name)
    max_loc = math.max(max_loc, #row.location)
    max_type = math.max(max_type, #row.type)
    max_req = math.max(max_req, #row.required)
  end
  for _, row in ipairs(param_rows) do
    local formatted = string.format(
      "%-" .. max_name .. "s  %-" .. max_loc .. "s  %-" .. max_type .. "s  %-" .. max_req .. "s  %s",
      row.name,
      row.location,
      row.type,
      row.required,
      row.desc
    )
    table.insert(lines, format_tag("Param", formatted))
  end

  -- Responses
  for _, resp in ipairs(ep.responses or {}) do
    local tag = (resp.status_code >= 200 and resp.status_code < 400) and "Success" or "Failure"
    local kind = resp.kind or "object"
    local parts = { tostring(resp.status_code), "{" .. kind .. "}" }
    if resp.type_name and resp.type_name ~= "" then
      table.insert(parts, resp.type_name)
    elseif kind ~= "empty" and kind ~= "string" then
      table.insert(parts, "object")
    end
    if resp.description and resp.description ~= "" then
      table.insert(parts, string.format('"%s"', resp.description))
    end
    table.insert(lines, format_tag(tag, table.concat(parts, " ")))
  end

  -- Security
  for _, sec in ipairs(ep.security or {}) do
    if sec.scopes and #sec.scopes > 0 then
      table.insert(lines, format_tag("Security", sec.name .. "[" .. table.concat(sec.scopes, ", ") .. "]"))
    else
      table.insert(lines, format_tag("Security", sec.name))
    end
  end

  -- Preserve unknown custom tags from existing doc if present
  if ep.existing_doc and ep.existing_doc.extra_lines then
    for _, extra in ipairs(ep.existing_doc.extra_lines) do
      table.insert(lines, "// " .. extra)
    end
  end

  -- Router
  if endpoint_mod.has_value(ep.path) and endpoint_mod.has_value(ep.method) then
    local rpath = to_swaggo_path(ep.path.value)
    local rmethod = string.lower(ep.method.value)
    table.insert(lines, format_tag("Router", string.format("%s [%s]", rpath, rmethod)))
  else
    table.insert(lines, "// TODO: @Router /path [method]")
  end

  return lines
end

---@param ep SpecforgeEndpoint
---@param existing_lines string[]
---@param cfg? table
---@return string[]
function M.update(ep, existing_lines, cfg)
  ep.existing_doc = ep.existing_doc or M.parse_existing(existing_lines)
  return M.generate(ep, cfg)
end

---@param ep SpecforgeEndpoint
---@param existing_lines string[]
---@param lang_adapter SpecforgeLanguageAdapter
---@param proj SpecforgeProject
---@return SpecforgeDiagnostic[]
function M.validate(ep, existing_lines, lang_adapter, proj)
  local diags = {}
  local parsed = M.parse_existing(existing_lines)
  if not parsed then
    return diags
  end

  local sev = vim.diagnostic.severity

  -- 1. Duplicate singletons
  for _, singleton in ipairs({ "summary", "router" }) do
    if (parsed.tag_counts[singleton] or 0) > 1 then
      table.insert(diags, {
        relative_line = parsed.line_map[singleton] or 1,
        severity = sev.WARN,
        code = "DUPLICATE_TAG",
        message = string.format("Duplicate @%s annotation in doc block", singleton),
      })
    end
  end

  -- Duplicate @Param (name + location)
  local seen_params = {}
  for _, p in ipairs(parsed.parameters) do
    local key = p.location .. ":" .. p.name
    if seen_params[key] then
      table.insert(diags, {
        relative_line = p.relative_line or 1,
        severity = sev.WARN,
        code = "DUPLICATE_PARAM",
        message = string.format("Duplicate @Param '%s' (%s)", p.name, p.location),
      })
    end
    seen_params[key] = true
  end

  -- 2. Router check vs discovered route
  if not parsed.path or not parsed.method then
    table.insert(diags, {
      relative_line = 1,
      severity = sev.ERROR,
      code = "MISSING_ROUTER",
      message = "Missing @Router annotation",
    })
  elseif endpoint_mod.has_value(ep.path) and endpoint_mod.has_value(ep.method) then
    local expected_path = to_swaggo_path(ep.path.value)
    local expected_method = string.lower(ep.method.value)
    local doc_path = to_swaggo_path(parsed.path)
    if doc_path ~= expected_path or parsed.method ~= expected_method then
      table.insert(diags, {
        relative_line = parsed.line_map.router or 1,
        severity = sev.WARN,
        code = "STALE_ROUTER",
        message = string.format(
          "@Router '%s [%s]' does not match discovered route '%s [%s]'",
          parsed.path,
          parsed.method,
          expected_path,
          expected_method
        ),
      })
    end
  end

  -- 3. Path parameter synchronization
  local route_path = endpoint_mod.has_value(ep.path) and ep.path.value or parsed.path
  local expected_path_params = {}
  for _, pname in ipairs(endpoint_mod.extract_path_params(route_path)) do
    expected_path_params[pname] = true
    if not seen_params["path:" .. pname] then
      table.insert(diags, {
        relative_line = 1,
        severity = sev.WARN,
        code = "MISSING_PATH_PARAM",
        message = string.format("Missing @Param for path parameter '%s'", pname),
      })
    end
  end
  for _, p in ipairs(parsed.parameters) do
    if p.location == "path" and not expected_path_params[p.name] then
      table.insert(diags, {
        relative_line = p.relative_line or 1,
        severity = sev.WARN,
        code = "EXTRA_PATH_PARAM",
        message = string.format("Path @Param '%s' is not present in route '%s'", p.name, route_path or ""),
      })
    end
  end

  -- 4. Request body consistency & type existence check
  if endpoint_mod.has_value(ep.request_body) then
    local expected_body_type = ep.request_body.value.type_name
    local doc_body_param = nil
    for _, p in ipairs(parsed.parameters) do
      if p.location == "body" then
        doc_body_param = p
        break
      end
    end
    if not doc_body_param then
      table.insert(diags, {
        relative_line = 1,
        severity = sev.WARN,
        code = "MISSING_BODY_PARAM",
        message = string.format("Handler binds '%s' but has no body @Param", expected_body_type),
      })
    elseif doc_body_param.type ~= expected_body_type then
      table.insert(diags, {
        relative_line = doc_body_param.relative_line or 1,
        severity = sev.WARN,
        code = "MISMATCHED_BODY_TYPE",
        message = string.format(
          "Body @Param type '%s' differs from bound type '%s'",
          doc_body_param.type,
          expected_body_type
        ),
      })
    end
  end

  -- 5. Verify referenced Go types exist
  if lang_adapter and lang_adapter.get_type_info then
    for _, p in ipairs(parsed.parameters) do
      if p.type ~= "object" and not lang_adapter.get_type_info(proj.root, p.type, ep.metadata.file) then
        table.insert(diags, {
          relative_line = p.relative_line or 1,
          severity = sev.ERROR,
          code = "UNKNOWN_TYPE",
          message = string.format("Referenced parameter type '%s' could not be resolved", p.type),
        })
      end
    end
    for _, r in ipairs(parsed.responses) do
      if r.type_name and r.type_name ~= "object" and r.type_name ~= "string" then
        if not lang_adapter.get_type_info(proj.root, r.type_name, ep.metadata.file) then
          table.insert(diags, {
            relative_line = r.relative_line or 1,
            severity = sev.ERROR,
            code = "UNKNOWN_TYPE",
            message = string.format("Referenced response type '%s' could not be resolved", r.type_name),
          })
        end
      end
    end
  end

  return diags
end

return M
