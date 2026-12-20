---Small language-neutral string helpers for metadata and documentation parsing.
local M = {}
local whitespace = { [" "] = true, ["\t"] = true, ["\n"] = true, ["\r"] = true, ["\f"] = true, ["\v"] = true }

---Trim ASCII whitespace from both ends of a string.
---@param value string Input text.
---@return string Trimmed text.
function M.trim(value)
	local first = 1
	local last = #value
	while first <= last and whitespace[value:sub(first, first)] do
		first = first + 1
	end
	while last >= first and whitespace[value:sub(last, last)] do
		last = last - 1
	end
	return value:sub(first, last)
end

---Split text on a literal separator, preserving empty fields when requested.
---@param value string Input text.
---@param separator string Non-empty literal separator.
---@param keep_empty? boolean Keep leading, trailing, and adjacent empty fields.
---@return string[] fields
function M.split(value, separator, keep_empty)
	assert(separator ~= "", "separator must not be empty")
	local fields = {}
	local start = 1
	while true do
		local at = value:find(separator, start, true)
		local field = value:sub(start, at and at - 1 or #value)
		if keep_empty or field ~= "" then
			fields[#fields + 1] = field
		end
		if not at then
			break
		end
		start = at + #separator
	end
	return fields
end

---Split a comma-separated list while respecting quoted strings and nested delimiters.
---@param value string Input argument list.
---@return string[] items
function M.split_args(value)
	local items, current = {}, {}
	local depth, quote, escaped = 0, nil, false
	for i = 1, #value do
		local ch = value:sub(i, i)
		if quote then
			current[#current + 1] = ch
			if escaped then
				escaped = false
			elseif ch == "\\" and quote ~= "`" then
				escaped = true
			elseif ch == quote then
				quote = nil
			end
		elseif ch == '"' or ch == "'" or ch == "`" then
			quote = ch
			current[#current + 1] = ch
		elseif ch == "(" or ch == "[" or ch == "{" then
			depth = depth + 1
			current[#current + 1] = ch
		elseif ch == ")" or ch == "]" or ch == "}" then
			depth = math.max(0, depth - 1)
			current[#current + 1] = ch
		elseif ch == "," and depth == 0 then
			local item = M.trim(table.concat(current))
			if item ~= "" then
				items[#items + 1] = item
			end
			current = {}
		else
			current[#current + 1] = ch
		end
	end
	local item = M.trim(table.concat(current))
	if item ~= "" then
		items[#items + 1] = item
	end
	return items
end

---Return the first whitespace-delimited token and the remaining text.
---@param value string Input text.
---@return string|nil token
---@return string rest
function M.first_token(value)
	local text = M.trim(value)
	local stop
	for i = 1, #text do
		if whitespace[text:sub(i, i)] then
			stop = i
			break
		end
	end
	if not stop then
		return text ~= "" and text or nil, ""
	end
	return text:sub(1, stop - 1), M.trim(text:sub(stop + 1))
end

return M
