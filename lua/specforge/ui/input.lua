local endpoint_mod = require("specforge.core.endpoint")

local M = {}

---@param endpoint SpecforgeEndpoint
---@param on_done fun(updated: boolean)
function M.edit_field(endpoint, on_done)
  local choices = {
    { key = "summary", label = "Summary" },
    { key = "method", label = "HTTP Method" },
    { key = "path", label = "Route Path" },
    { key = "success", label = "Success Response (e.g. 201 PostResponse)" },
    { key = "tags", label = "Tags (comma-separated)" },
    { key = "request_body", label = "Request Body Type" },
  }

  vim.ui.select(choices, {
    prompt = "Select field to edit:",
    format_item = function(item)
      return item.label
    end,
  }, function(choice)
    if not choice then
      on_done(false)
      return
    end

    if choice.key == "summary" then
      vim.ui.input({
        prompt = "Summary: ",
        default = endpoint_mod.has_value(endpoint.summary) and endpoint.summary.value or "",
      }, function(val)
        if val and val ~= "" then
          endpoint.summary = endpoint_mod.inferred(val, "user", 1.0, "user input")
          on_done(true)
        else
          on_done(false)
        end
      end)
    elseif choice.key == "method" then
      vim.ui.input({
        prompt = "HTTP Method (GET/POST/PUT/PATCH/DELETE): ",
        default = endpoint_mod.has_value(endpoint.method) and endpoint.method.value or "GET",
      }, function(val)
        if val and val ~= "" then
          endpoint.method = endpoint_mod.inferred(string.upper(val), "user", 1.0, "user input")
          on_done(true)
        else
          on_done(false)
        end
      end)
    elseif choice.key == "path" then
      vim.ui.input({
        prompt = "Route Path (e.g. /posts/{id}): ",
        default = endpoint_mod.has_value(endpoint.path) and endpoint.path.value or "/",
      }, function(val)
        if val and val ~= "" then
          local norm = endpoint_mod.normalize_path(val)
          endpoint.path = endpoint_mod.inferred(norm, "user", 1.0, "user input")
          for _, pname in ipairs(endpoint_mod.extract_path_params(norm)) do
            endpoint_mod.upsert_parameter(endpoint, {
              name = pname,
              location = "path",
              type = "string",
              required = true,
              source = "user",
              confidence = 1.0,
            })
          end
          on_done(true)
        else
          on_done(false)
        end
      end)
    elseif choice.key == "success" then
      local current_default = "200 "
      for _, r in ipairs(endpoint.responses or {}) do
        if r.status_code >= 200 and r.status_code < 300 then
          current_default = tostring(r.status_code) .. (r.type_name and (" " .. r.type_name) or "")
          break
        end
      end
      vim.ui.input({
        prompt = "Success Response (<status> <TypeName>): ",
        default = current_default,
      }, function(val)
        if val and val ~= "" then
          local code_str, typ = val:match("^(%d+)%s*(.*)$")
          local code = tonumber(code_str)
          if code then
            typ = (typ and typ ~= "") and typ or nil
            local kind = typ and (typ:sub(1, 2) == "[]" and "array" or "object") or "empty"
            endpoint_mod.upsert_response(endpoint, {
              status_code = code,
              type_name = typ,
              kind = kind,
              source = "user",
              confidence = 1.0,
            })
            on_done(true)
            return
          end
        end
        on_done(false)
      end)
    elseif choice.key == "tags" then
      local cur = endpoint_mod.has_value(endpoint.tags) and table.concat(endpoint.tags.value, ", ") or ""
      vim.ui.input({
        prompt = "Tags (comma-separated): ",
        default = cur,
      }, function(val)
        if val and val ~= "" then
          local tags = {}
          for t in val:gmatch("[^,]+") do
            local ct = t:gsub("^%s+", ""):gsub("%s+$", "")
            if ct ~= "" then
              table.insert(tags, ct)
            end
          end
          if #tags > 0 then
            endpoint.tags = endpoint_mod.inferred(tags, "user", 1.0, "user input")
            on_done(true)
            return
          end
        end
        on_done(false)
      end)
    elseif choice.key == "request_body" then
      local cur = endpoint_mod.has_value(endpoint.request_body) and endpoint.request_body.value.type_name or ""
      vim.ui.input({
        prompt = "Request Body Type: ",
        default = cur,
      }, function(val)
        if val and val ~= "" then
          endpoint.request_body = endpoint_mod.inferred({
            type_name = val,
            content_type = "application/json",
            required = true,
            binding_kind = "json",
          }, "user", 1.0, "user input")
          on_done(true)
        else
          on_done(false)
        end
      end)
    end
  end)
end

return M
