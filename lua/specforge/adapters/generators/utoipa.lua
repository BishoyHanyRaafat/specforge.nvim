local endpoint = require("specforge.core.endpoint")
local text = require("specforge.adapters.common").text

local M = {
	name = "utoipa",
	languages = { "rust" },
	frameworks = { "axum" },
}

local function quote(value)
	local out = { '"' }
	for i = 1, #value do
		local char = value:sub(i, i)
		if char == "\\" or char == '"' then
			out[#out + 1] = "\\"
		end
		out[#out + 1] = char
	end
	out[#out + 1] = '"'
	return table.concat(out)
end

local function quoted_field(value, key)
	local start = value:find(key .. " = ", 1, true)
	if not start then
		return nil
	end
	start = start + #key + 3
	if value:sub(start, start) ~= '"' then
		return nil
	end
	local chars, escaped = {}, false
	for i = start + 1, #value do
		local char = value:sub(i, i)
		if escaped then
			chars[#chars + 1] = char
			escaped = false
		elseif char == "\\" then
			escaped = true
		elseif char == '"' then
			return table.concat(chars)
		else
			chars[#chars + 1] = char
		end
	end
	return nil
end

---Parse a generated or existing utoipa path attribute.
---@param lines string[] Rust source or attribute lines.
---@return table|nil parsed Path, method, summary, and description fields.
function M.parse_existing(lines)
	if type(lines) ~= "table" then
		return nil
	end
	local attribute
	local collecting = false
	for _, line in ipairs(lines) do
		if line:find("#[utoipa::path(", 1, true) then
			collecting = true
		end
		if collecting then
			attribute = (attribute or "") .. " " .. text.trim(line)
			if line:find(")]", 1, true) then
				break
			end
		end
	end
	if not attribute then
		return nil
	end
	local path_open = attribute:find("path(", 1, true)
	local method_token = path_open and text.first_token(attribute:sub(path_open + 5))
	local method = method_token and text.split(method_token, ",")[1]
	local path = quoted_field(attribute, "path")
	if not method or not path then
		return nil
	end
	return {
		method = method:lower(),
		path = path,
		summary = quoted_field(attribute, "summary"),
		description = quoted_field(attribute, "description"),
		tag_counts = {},
		line_map = { router = 1 },
		extra_lines = {},
	}
end

local function render_params(ep)
	local params = {}
	for _, param in ipairs(ep.parameters or {}) do
		if param.location ~= "body" then
			local location = param.location:sub(1, 1):upper() .. param.location:sub(2)
			local value = "(" .. quote(param.name) .. " = " .. (param.type or "String") .. ", " .. location
			if param.description and param.description ~= "" then
				value = value .. ", description = " .. quote(param.description)
			end
			params[#params + 1] = value .. ")"
		end
	end
	return params
end

---Render an endpoint as a utoipa Rust path attribute.
---@param ep SpecforgeEndpoint Inferred endpoint.
---@param _config? table Generator configuration.
---@return string[] lines Rust attribute lines.
function M.generate(ep, _config)
	if not endpoint.has_value(ep.path) or not endpoint.has_value(ep.method) then
		error("utoipa requires an inferred route method and path")
	end
	local lines = {
		"#[utoipa::path(",
		"    " .. ep.method.value:lower() .. ",",
		"    path = " .. quote(endpoint.normalize_path(ep.path.value)) .. ",",
	}
	local params = render_params(ep)
	if #params > 0 then
		lines[#lines + 1] = "    params(" .. table.concat(params, ", ") .. "),"
	end
	if endpoint.has_value(ep.request_body) then
		lines[#lines + 1] = "    request_body = " .. ep.request_body.value.type_name .. ","
	end
	if endpoint.has_value(ep.summary) then
		lines[#lines + 1] = "    summary = " .. quote(ep.summary.value) .. ","
	end
	if endpoint.has_value(ep.description) then
		lines[#lines + 1] = "    description = " .. quote(ep.description.value) .. ","
	end
	local responses = {}
	for _, response in ipairs(ep.responses or {}) do
		local item = "(status = " .. tostring(response.status_code)
		if response.description then
			item = item .. ", description = " .. quote(response.description)
		end
		if response.type_name then
			item = item .. ", body = " .. response.type_name
		end
		responses[#responses + 1] = item .. ")"
	end
	if #responses > 0 then
		lines[#lines + 1] = "    responses(" .. table.concat(responses, ", ") .. "),"
	end
	lines[#lines + 1] = ")]"
	return lines
end

---Update an existing utoipa attribute from the endpoint.
---@param ep SpecforgeEndpoint Inferred endpoint with existing fields merged.
---@param _existing_lines string[] Existing attribute lines.
---@param config? table Generator configuration.
---@return string[] lines Updated Rust attribute.
function M.update(ep, _existing_lines, config)
	return M.generate(ep, config)
end

---Validate route metadata in an existing utoipa attribute.
---@param ep SpecforgeEndpoint Expected endpoint.
---@param existing_lines string[] Existing Rust source/attribute lines.
---@param _lang_adapter SpecforgeLanguageAdapter Unused by route validation.
---@param _project SpecforgeProject Unused by route validation.
---@return SpecforgeDiagnostic[] diagnostics
function M.validate(ep, existing_lines, _lang_adapter, _project)
	local parsed = M.parse_existing(existing_lines)
	if not parsed then
		return {
			{
				relative_line = 1,
				severity = vim.diagnostic.severity.ERROR,
				code = "MISSING_UTOIPA_PATH",
				message = "Missing #[utoipa::path(...)] attribute",
			},
		}
	end
	if endpoint.has_value(ep.path) and endpoint.has_value(ep.method) then
		if parsed.path ~= endpoint.normalize_path(ep.path.value) or parsed.method ~= ep.method.value:lower() then
			return {
				{
					relative_line = 1,
					severity = vim.diagnostic.severity.WARN,
					code = "STALE_ROUTE",
					message = "utoipa path attribute does not match the discovered route",
				},
			}
		end
	end
	return {}
end

return M
