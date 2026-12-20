local endpoint = require("specforge.core.endpoint")
local parser = require("specforge.adapters.generators.swaggo.parse")

local M = {}

local function has_value(value)
	return endpoint.has_value(value)
end

local function format_tag(tag, value)
	return "// @" .. tag .. string.rep(" ", math.max(1, 13 - #tag)) .. value
end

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

local function param_rows(ep)
	local rows = {}
	for _, param in ipairs(ep.parameters or {}) do
		rows[#rows + 1] = {
			name = param.name,
			location = param.location,
			type = param.type or "string",
			required = param.required and "true" or "false",
			description = quote(param.description or (param.name .. " parameter")),
		}
	end
	if has_value(ep.request_body) then
		local body = ep.request_body.value
		rows[#rows + 1] = {
			name = "request",
			location = "body",
			type = body.type_name or "object",
			required = body.required ~= false and "true" or "false",
			description = quote(body.description or "Request payload"),
		}
	end
	return rows
end

local function render_params(lines, rows)
	local widths = { name = 0, location = 0, type = 0, required = 0 }
	for _, row in ipairs(rows) do
		for key, width in pairs(widths) do
			widths[key] = math.max(width, #row[key])
		end
	end
	for _, row in ipairs(rows) do
		local value = string.format(
			"%-"
				.. widths.name
				.. "s  %-"
				.. widths.location
				.. "s  %-"
				.. widths.type
				.. "s  %-"
				.. widths.required
				.. "s  %s",
			row.name,
			row.location,
			row.type,
			row.required,
			row.description
		)
		lines[#lines + 1] = format_tag("Param", value)
	end
end

local function render_responses(lines, responses)
	for _, response in ipairs(responses or {}) do
		local tag = response.status_code >= 200 and response.status_code < 400 and "Success" or "Failure"
		local kind = response.kind or "object"
		local parts = { tostring(response.status_code), "{" .. kind .. "}" }
		if response.type_name and response.type_name ~= "" then
			parts[#parts + 1] = response.type_name
		elseif kind ~= "empty" and kind ~= "string" then
			parts[#parts + 1] = "object"
		end
		if response.description and response.description ~= "" then
			parts[#parts + 1] = quote(response.description)
		end
		lines[#lines + 1] = format_tag(tag, table.concat(parts, " "))
	end
end

---Render an endpoint as Swaggo godoc annotations.
---@param ep SpecforgeEndpoint Normalized endpoint to render.
---@param _config? table Reserved generator configuration.
---@return string[] lines Annotation comment lines.
function M.generate(ep, _config)
	if type(ep) ~= "table" then
		error("Swaggo generator expects an endpoint table")
	end
	local name = has_value(ep.name) and ep.name.value or (ep.metadata and ep.metadata.handler) or "Handler"
	local lines = { "// " .. name .. " godoc", "//" }
	lines[#lines + 1] = format_tag("Summary", has_value(ep.summary) and ep.summary.value or name)

	if has_value(ep.description) then
		for index, description in ipairs(vim.split(ep.description.value, "\n", { plain = true })) do
			lines[#lines + 1] = index == 1 and format_tag("Description", description)
				or ("//              " .. description)
		end
	end
	for _, field in ipairs({ { "Tags", ep.tags }, { "Accept", ep.accept }, { "Produce", ep.produce } }) do
		if has_value(field[2]) then
			lines[#lines + 1] = format_tag(field[1], table.concat(field[2].value, ", "))
		end
	end

	render_params(lines, param_rows(ep))
	render_responses(lines, ep.responses)
	for _, security in ipairs(ep.security or {}) do
		local value = security.name
		if security.scopes and #security.scopes > 0 then
			value = value .. "[" .. table.concat(security.scopes, ", ") .. "]"
		end
		lines[#lines + 1] = format_tag("Security", value)
	end
	for _, extra in ipairs(ep.existing_doc and ep.existing_doc.extra_lines or {}) do
		lines[#lines + 1] = "// " .. extra
	end

	if has_value(ep.path) and has_value(ep.method) then
		lines[#lines + 1] =
			format_tag("Router", endpoint.normalize_path(ep.path.value) .. " [" .. ep.method.value:lower() .. "]")
	else
		lines[#lines + 1] = "// TODO: @Router /path [method]"
	end
	return lines
end

---Update existing documentation while carrying forward custom annotations.
---@param ep SpecforgeEndpoint Endpoint with inferred and existing values merged.
---@param existing_lines string[] Existing Go comment lines.
---@param config? table Generator config.
---@return string[] lines Updated annotation comment lines.
function M.update(ep, existing_lines, config)
	ep.existing_doc = ep.existing_doc or parser.parse(existing_lines)
	return M.generate(ep, config)
end

return M
