local Popup = require("nui.popup")
local event = require("nui.utils.autocmd").event

local endpoint_mod = require("specforge.core.endpoint")
local input_ui = require("specforge.ui.input")

local M = {}

---@class SpecforgeNuiPopup
---@field bufnr integer
---@field winid integer|nil
---@field unmount fun(self: SpecforgeNuiPopup)
---@field map fun(self: SpecforgeNuiPopup, mode: string, lhs: string, callback: function, opts?: table)
---@field on fun(self: SpecforgeNuiPopup, event: any, callback: function)

---@class SpecforgePreviewOptions
---@field endpoint SpecforgeEndpoint
---@field render_fn fun(ep: SpecforgeEndpoint): string[]
---@field on_confirm fun(ep: SpecforgeEndpoint, doc_lines: string[])
---@field ui_config? table
---@field title? string

---@param field SpecforgeInferredValue|nil
---@return string
local function fmt_inferred(field)
	if not endpoint_mod.has_value(field) then
		return "<missing>"
	end
	---@cast field SpecforgeInferredValue

	local val = type(field.value) == "table" and table.concat(field.value, ", ") or tostring(field.value)

	return string.format("%s", val, field.source)
end

---@param ep SpecforgeEndpoint
---@param doc_lines string[]
---@return string[]
local function build_preview_lines(ep, doc_lines)
	local lines = {
		"Handler:   " .. (ep.id ~= "" and ep.id or ep.metadata.handler),
		"Method:    " .. fmt_inferred(ep.method),
		"Route:     " .. fmt_inferred(ep.path),
		"Summary:   " .. fmt_inferred(ep.summary),
		"Tags:      " .. fmt_inferred(ep.tags),
	}

	if endpoint_mod.has_value(ep.request_body) then
		local rb = ep.request_body.value
		table.insert(lines, string.format("Body:      %s (%s)", rb.type_name, rb.content_type))
	else
		table.insert(lines, "Body:      <none>")
	end

	local missing = endpoint_mod.missing_fields(ep)

	if #missing > 0 then
		table.insert(lines, "")
		table.insert(lines, "Needs your input:")

		for _, m in ipairs(missing) do
			table.insert(lines, "  • " .. m.label)
		end
	end

	table.insert(lines, "")
	table.insert(lines, string.rep("─", 60))

	for _, dl in ipairs(doc_lines) do
		table.insert(lines, dl)
	end

	table.insert(lines, string.rep("─", 60))
	table.insert(lines, "[y / <CR>] Apply   [e] Edit field")

	return lines
end

---@param title string
---@param lines string[]
---@param ui_cfg? table
---@return SpecforgeNuiPopup
local function open_popup(title, lines, ui_cfg)
	ui_cfg = ui_cfg or {}

	local max_w = ui_cfg.max_width or 92
	local max_h = ui_cfg.max_height or 30

	local width = 56

	for _, line in ipairs(lines) do
		width = math.max(width, vim.fn.strdisplaywidth(line) + 4)
	end

	width = math.min(width, max_w, vim.o.columns - 4)

	local height = math.min(#lines, max_h, vim.o.lines - 4)

	local popup = Popup({
		enter = true,
		focusable = true,

		position = {
			row = math.max(0, math.floor((vim.o.lines - height) / 2) - 1),
			col = math.max(0, math.floor((vim.o.columns - width) / 2)),
		},

		size = {
			width = width,
			height = height,
		},

		border = {
			style = ui_cfg.border or "rounded",
			text = {
				top = " " .. title .. " ",
				top_align = "center",
			},
		},

		buf_options = {
			modifiable = true,
			readonly = false,
			filetype = "markdown",
			buftype = "nofile",
			bufhidden = "wipe",
			swapfile = false,
		},

		win_options = {
			wrap = false,
			number = false,
			relativenumber = false,
			cursorline = false,
			winhighlight = "Normal:Normal,FloatBorder:FloatBorder",
		},
	})

	popup:mount()

	vim.api.nvim_buf_set_lines(popup.bufnr, 0, -1, false, lines)
	vim.bo[popup.bufnr].modifiable = false

	return popup
end

---@param title string
---@param lines string[]
---@param ui_cfg? table
function M.show_text(title, lines, ui_cfg)
	local popup = open_popup(title, lines, ui_cfg)

	local function close()
		if popup.winid and vim.api.nvim_win_is_valid(popup.winid) then
			popup:unmount()
		end
	end

	popup:map("n", "q", close, { noremap = true, nowait = true })
	popup:map("n", "<Esc>", close, { noremap = true, nowait = true })
end

---@param opts SpecforgePreviewOptions
function M.confirm_endpoint(opts)
	local ep = opts.endpoint
	local doc_lines = opts.render_fn(ep)

	local lines = build_preview_lines(ep, doc_lines)

	local popup = open_popup(opts.title or "Specforge Preview", lines, opts.ui_config)

	local finished = false

	local function close()
		if finished then
			return
		end

		finished = true

		if popup.winid and vim.api.nvim_win_is_valid(popup.winid) then
			popup:unmount()
		end
	end

	local function refresh()
		doc_lines = opts.render_fn(ep)

		local updated = build_preview_lines(ep, doc_lines)

		if not vim.api.nvim_buf_is_valid(popup.bufnr) then
			return
		end

		vim.bo[popup.bufnr].modifiable = true

		vim.api.nvim_buf_set_lines(popup.bufnr, 0, -1, false, updated)

		vim.bo[popup.bufnr].modifiable = false
	end

	local function accept()
		if finished then
			return
		end

		close()
		opts.on_confirm(ep, doc_lines)
	end

	local function edit()
		input_ui.edit_field(ep, function(changed)
			if finished then
				return
			end

			if changed then
				refresh()
			end
		end)
	end

	popup:map("n", "y", accept, { noremap = true })
	popup:map("n", "<CR>", accept, { noremap = true })
	popup:map("n", "e", edit, { noremap = true })
	popup:map("n", "q", close, { noremap = true })
	popup:map("n", "<Esc>", close, { noremap = true })

	popup:on(event.BufWipeout, function()
		finished = true
	end)
end

return M
