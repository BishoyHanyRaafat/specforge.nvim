local endpoint_mod = require("specforge.core.endpoint")

local Menu = require("nui.menu")
local Input = require("nui.input")

local M = {}

local choices = {
	{ key = "summary", label = "Summary" },
	{ key = "method", label = "HTTP Method" },
	{ key = "path", label = "Route Path" },
	{ key = "success", label = "Success Response" },
	{ key = "tags", label = "Tags" },
	{ key = "request_body", label = "Request Body Type" },
}

local function get_default(endpoint, key)
	if key == "summary" then
		return endpoint_mod.has_value(endpoint.summary) and endpoint.summary.value or ""
	elseif key == "method" then
		return endpoint_mod.has_value(endpoint.method) and endpoint.method.value or "GET"
	elseif key == "path" then
		return endpoint_mod.has_value(endpoint.path) and endpoint.path.value or "/"
	elseif key == "success" then
		for _, r in ipairs(endpoint.responses or {}) do
			if r.status_code >= 200 and r.status_code < 300 then
				return tostring(r.status_code) .. (r.type_name and (" " .. r.type_name) or "")
			end
		end
		return "200 "
	elseif key == "tags" then
		return endpoint_mod.has_value(endpoint.tags) and table.concat(endpoint.tags.value, ", ") or ""
	elseif key == "request_body" then
		return endpoint_mod.has_value(endpoint.request_body) and endpoint.request_body.value.type_name or ""
	end

	return ""
end

local function update_field(endpoint, key, val)
	if not val or val == "" then
		return false
	end

	if key == "summary" then
		endpoint.summary = endpoint_mod.inferred(val, "user", 1.0, "user input")
	elseif key == "method" then
		endpoint.method = endpoint_mod.inferred(string.upper(val), "user", 1.0, "user input")
	elseif key == "path" then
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
	elseif key == "success" then
		local code_str, typ = val:match("^(%d+)%s*(.*)$")
		local code = tonumber(code_str)

		if not code then
			return false
		end

		typ = (typ and typ ~= "") and typ or nil

		local kind = typ and (typ:sub(1, 2) == "[]" and "array" or "object") or "empty"

		endpoint_mod.upsert_response(endpoint, {
			status_code = code,
			type_name = typ,
			kind = kind,
			source = "user",
			confidence = 1.0,
		})
	elseif key == "tags" then
		local tags = {}

		for t in val:gmatch("[^,]+") do
			local ct = t:gsub("^%s+", ""):gsub("%s+$", "")

			if ct ~= "" then
				table.insert(tags, ct)
			end
		end

		if #tags == 0 then
			return false
		end

		endpoint.tags = endpoint_mod.inferred(tags, "user", 1.0, "user input")
	elseif key == "request_body" then
		endpoint.request_body = endpoint_mod.inferred({
			type_name = val,
			content_type = "application/json",
			required = true,
			binding_kind = "json",
		}, "user", 1.0, "user input")
	else
		return false
	end

	return true
end

local function open_input(endpoint, choice, on_done)
	local popup

	popup = Input({
		position = "50%",
		size = {
			width = 55,
		},
		border = {
			style = "rounded",
			text = {
				top = " " .. choice.label .. " ",
				top_align = "center",
			},
		},
		win_options = {
			winhighlight = "Normal:Normal,FloatBorder:FloatBorder",
		},
	}, {
		prompt = "> ",
		default_value = get_default(endpoint, choice.key),
		on_submit = function(value)
			popup:unmount()
			on_done(update_field(endpoint, choice.key, value))
		end,
	})

	popup:mount()

	popup:map("n", "<Esc>", function()
		popup:unmount()
		on_done(false)
	end, { noremap = true })
end

---@param endpoint SpecforgeEndpoint
---@param on_done fun(updated: boolean)
function M.edit_field(endpoint, on_done)
	local finished = false

	local function done(updated)
		if finished then
			return
		end

		finished = true
		on_done(updated)
	end

	local lines = {}

	for _, choice in ipairs(choices) do
		table.insert(lines, Menu.item(choice.label, choice))
	end

	local menu

	menu = Menu({
		position = "50%",
		size = {
			width = 40,
			height = #choices,
		},
		border = {
			style = "rounded",
			text = {
				top = " Edit Endpoint ",
				top_align = "center",
			},
		},
	}, {
		lines = lines,
		max_width = 40,
		keymap = {
			focus_next = { "j", "<Down>" },
			focus_prev = { "k", "<Up>" },
			close = { "<Esc>", "q" },
			submit = { "<CR>" },
		},
		on_submit = function(item)
			menu:unmount()
			open_input(endpoint, item, done)
		end,
		on_close = function()
			done(false)
		end,
	})

	menu:mount()
end

return M
