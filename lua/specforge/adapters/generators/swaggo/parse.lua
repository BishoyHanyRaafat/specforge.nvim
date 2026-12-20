local text = require("specforge.adapters.common").text

local M = {}

local function comment_text(line)
	local value = text.trim(line)
	if value:sub(1, 2) ~= "//" then
		return ""
	end
	value = value:sub(3)
	if value:sub(1, 1) == " " then
		value = value:sub(2)
	end
	return text.trim(value)
end

local function ends_with(value, suffix)
	return value:sub(-#suffix) == suffix
end

local function take_words(value, count)
	local words, rest = {}, text.trim(value)
	for _ = 1, count do
		local token, remaining = text.first_token(rest)
		if not token then
			return words, rest
		end
		words[#words + 1] = token
		rest = remaining
	end
	return words, rest
end

local function quoted_value(value)
	value = text.trim(value)
	if #value < 2 or value:sub(1, 1) ~= '"' or value:sub(-1) ~= '"' then
		return nil
	end
	return value:sub(2, -2)
end

local function parse_param(rest, line)
	local words, description = take_words(rest, 4)
	if #words < 4 then
		return nil
	end
	return {
		name = words[1],
		location = words[2],
		type = words[3],
		required = words[4] == "true",
		description = quoted_value(description),
		relative_line = line,
	}
end

local function parse_response(rest, line, failure)
	local words, tail = take_words(rest, 2)
	local status = tonumber(words[1])
	local kind_token = words[2]
	if not status or not kind_token or kind_token:sub(1, 1) ~= "{" or kind_token:sub(-1) ~= "}" then
		return nil
	end

	local kind = kind_token:sub(2, -2)
	local type_name
	local description
	tail = text.trim(tail)
	if tail:sub(1, 1) == '"' then
		description = quoted_value(tail)
	else
		type_name, tail = text.first_token(tail)
		description = quoted_value(tail)
	end

	return {
		status_code = status,
		kind = kind ~= "" and kind or "object",
		type_name = type_name,
		description = description,
		is_failure = failure,
		relative_line = line,
	}
end

local function parse_router(rest)
	local path, tail = text.first_token(rest)
	if not path then
		return nil
	end
	tail = text.trim(tail)
	if tail:sub(1, 1) ~= "[" or tail:sub(-1) ~= "]" then
		return nil
	end
	local method = text.trim(tail:sub(2, -2)):lower()
	if method == "" then
		return nil
	end
	return path, method
end

local function parse_list(value)
	local values = {}
	for _, item in ipairs(text.split(value, ",")) do
		local trimmed = text.trim(item)
		if trimmed ~= "" then
			values[#values + 1] = trimmed
		end
	end
	return values
end

local tag_handlers = {
	summary = function(parsed, rest)
		parsed.summary = text.trim(rest)
	end,
	description = function(parsed, rest, line, state)
		state.description_lines[#state.description_lines + 1] = text.trim(rest)
		state.in_description = true
	end,
	tags = function(parsed, rest)
		vim.list_extend(parsed.tags, parse_list(rest))
	end,
	accept = function(parsed, rest)
		vim.list_extend(parsed.accept, parse_list(rest))
	end,
	produce = function(parsed, rest)
		vim.list_extend(parsed.produce, parse_list(rest))
	end,
	param = function(parsed, rest, line)
		local param = parse_param(rest, line)
		if param then
			parsed.parameters[#parsed.parameters + 1] = param
		end
	end,
	success = function(parsed, rest, line)
		local response = parse_response(rest, line, false)
		if response then
			parsed.responses[#parsed.responses + 1] = response
		end
	end,
	failure = function(parsed, rest, line)
		local response = parse_response(rest, line, true)
		if response then
			parsed.responses[#parsed.responses + 1] = response
		end
	end,
	security = function(parsed, rest)
		local name = text.first_token(rest)
		if name then
			parsed.security[#parsed.security + 1] = { name = name }
		end
	end,
	router = function(parsed, rest)
		parsed.path, parsed.method = parse_router(rest)
	end,
}

---Parse a Swaggo comment block into fields and source line metadata.
---@param lines string[] Go comment lines.
---@return table|nil parsed Parsed annotations, or nil for an empty block.
function M.parse(lines)
	if type(lines) ~= "table" or #lines == 0 then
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
	local state = { description_lines = {}, in_description = false }

	for line_number, line in ipairs(lines) do
		local value = comment_text(line)
		if line_number == 1 and ends_with(value, "godoc") then
			parsed.header_line = value
			state.in_description = false
		elseif value:sub(1, 1) == "@" then
			state.in_description = false
			local tag, rest = text.first_token(value:sub(2))
			if tag then
				tag = tag:lower()
				parsed.tag_counts[tag] = (parsed.tag_counts[tag] or 0) + 1
				parsed.line_map[tag] = parsed.line_map[tag] or line_number
				local handler = tag_handlers[tag]
				if handler then
					handler(parsed, rest, line_number, state)
				else
					parsed.extra_lines[#parsed.extra_lines + 1] = value
				end
			end
		elseif state.in_description and value ~= "" then
			state.description_lines[#state.description_lines + 1] = value
		elseif value ~= "" and value:sub(1, 6) ~= "TODO:" then
			parsed.extra_lines[#parsed.extra_lines + 1] = value
		end
	end

	if #state.description_lines > 0 then
		parsed.description = table.concat(state.description_lines, "\n")
	end
	return parsed
end

return M
