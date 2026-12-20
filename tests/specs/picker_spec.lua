local endpoint = require("specforge.core.endpoint")
local picker_module = "specforge.ui.picker"

describe("Endpoint picker selection", function()
	it("opens the discovered handler source at its recorded line", function()
		local root = vim.fn.tempname() .. "-picker"
		vim.fn.mkdir(root, "p")
		local filepath = root .. "/handler file.go"
		vim.fn.writefile({ "package handlers", "", "func GetPost() {}" }, filepath)
		local original_buf = vim.api.nvim_get_current_buf()
		local original_picker = package.loaded[picker_module]
		local original_menu = package.loaded["nui.menu"]
		local original_telescope = package.preload["telescope.pickers"]
		local on_submit

		package.loaded[picker_module] = nil
		package.loaded["nui.menu"] = setmetatable({
			item = function(label, value)
				return { label = label, value = value }
			end,
		}, {
			__call = function(_, _, opts)
				on_submit = opts.on_submit
				return { mount = function() end, unmount = function() end }
			end,
		})
		package.preload["telescope.pickers"] = function()
			error("Telescope is not installed")
		end

		local ok, err = xpcall(function()
			local picker = require(picker_module)
			local item = endpoint.new({
				metadata = { file = filepath, handler = "GetPost", start_line = 3, end_line = 3 },
			})
			picker.show_endpoints({ item }, {})
			assert.is_not_nil(on_submit)
			on_submit(item)
			assert.are.equal(vim.fn.resolve(filepath), vim.fn.resolve(vim.api.nvim_buf_get_name(0)))
			assert.are.equal(3, vim.api.nvim_win_get_cursor(0)[1])
		end, debug.traceback)

		package.loaded[picker_module] = original_picker
		package.loaded["nui.menu"] = original_menu
		package.preload["telescope.pickers"] = original_telescope
		vim.api.nvim_set_current_buf(original_buf)
		vim.fn.delete(root, "rf")
		assert.is_true(ok, err)
	end)
end)
