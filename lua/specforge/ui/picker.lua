local Menu = require("nui.menu")
local endpoint = require("specforge.core.endpoint")

local M = {}

local function endpoint_label(item)
	local method = endpoint.has_value(item.method) and item.method.value or "?"
	local path = endpoint.has_value(item.path) and item.path.value or "?"
	local handler = item.id ~= "" and item.id or item.metadata.handler or "<unknown>"
	return string.format("%-7s %-32s %s", method, path, handler)
end

local function jump_to_endpoint(item)
	local file = item.metadata and item.metadata.file
	if type(file) ~= "string" or file == "" then
		vim.notify("specforge: Selected endpoint has no source file", vim.log.levels.WARN)
		return
	end
	local ok, err = pcall(vim.cmd.edit, vim.fn.fnameescape(file))
	if not ok then
		vim.notify("specforge: Unable to open handler: " .. tostring(err), vim.log.levels.WARN)
		return
	end
	local line = math.max(1, item.metadata and item.metadata.start_line or 1)
	vim.api.nvim_win_set_cursor(0, { line, 0 })
	vim.cmd.normal({ "zz", bang = true })
end

local function telescope_picker(endpoints)
	local ok, pickers = pcall(require, "telescope.pickers")
	if not ok then
		return false
	end
	local finders_ok, finders = pcall(require, "telescope.finders")
	local conf_ok, conf = pcall(require, "telescope.config")
	local actions_ok, actions = pcall(require, "telescope.actions")
	local state_ok, action_state = pcall(require, "telescope.actions.state")
	if not (finders_ok and conf_ok and actions_ok and state_ok) then
		return false
	end

	pickers
		.new({}, {
			prompt_title = "Specforge API Endpoints",
			finder = finders.new_table({
				results = endpoints,
				entry_maker = function(item)
					return { value = item, display = endpoint_label(item), ordinal = endpoint_label(item) }
				end,
			}),
			sorter = conf.values.generic_sorter({}),
			attach_mappings = function(prompt_bufnr)
				actions.select_default:replace(function()
					local selection = action_state.get_selected_entry()
					actions.close(prompt_bufnr)
					if selection then
						jump_to_endpoint(selection.value)
					end
				end)
				return true
			end,
		})
		:find()
	return true
end

---Open a NUI picker for discovered endpoints and jump to the selected handler.
---@param endpoints SpecforgeEndpoint[] Discovered endpoints.
---@param ui_config? table NUI menu border style options.
function M.show_endpoints(endpoints, ui_config)
	if #endpoints == 0 then
		require("specforge.ui.preview").show_text("Specforge Endpoints", { "No endpoints found." }, ui_config)
		return
	end
	local telescope_ok, handled = pcall(telescope_picker, endpoints)
	if telescope_ok and handled then
		return
	end

	local lines = {}
	for _, item in ipairs(endpoints) do
		lines[#lines + 1] = Menu.item(endpoint_label(item), item)
	end

	local menu
	menu = Menu({
		position = "50%",
		size = {
			width = math.min(96, math.max(48, vim.o.columns - 4)),
			height = math.min(#lines, math.max(1, vim.o.lines - 6)),
		},
		border = {
			style = (ui_config and ui_config.border) or "rounded",
			text = { top = " API Endpoints ", top_align = "center" },
		},
	}, {
		lines = lines,
		keymap = {
			focus_next = { "j", "<Down>" },
			focus_prev = { "k", "<Up>" },
			close = { "<Esc>", "q" },
			submit = { "<CR>" },
		},
		on_submit = function(item)
			menu:unmount()
			jump_to_endpoint(item)
		end,
	})

	menu:mount()
end

return M
