local T = require("specforge_test_support")
local root = T.root
local fixture_root = T.fixture_root
local axum_fixture_root = T.axum_fixture_root
local specforge = T.specforge
local endpoint_mod = T.endpoint_mod
local contracts = T.contracts
local config_mod = T.config_mod
local project_mod = T.project_mod
local go_adapter = T.go_adapter
local rust_adapter = T.rust_adapter
local gin_adapter = T.gin_adapter
local axum_adapter = T.axum_adapter
local swaggo = T.swaggo
local utoipa = T.utoipa
local discovery = T.discovery
local inference = T.inference
local validation = T.validation
local engine = T.engine
local common = T.common
local endpoint_picker = T.endpoint_picker
local require_value = T.require_value
local open_file = T.open_file
local assert_adapter_contract = T.assert_adapter_contract
local adapter_suite = T.adapter_suite

describe("End-to-End Engine Buffer Flow", function()
	it("does not apply generation after an asynchronous route lookup becomes stale", function()
		local post_file = fixture_root .. "/handlers/post.go"
		local lines = vim.fn.readfile(post_file)
		local buf = vim.api.nvim_create_buf(false, true)
		vim.api.nvim_buf_set_name(buf, post_file)
		vim.bo[buf].filetype = "go"
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
		vim.api.nvim_set_current_buf(buf)
		local cursor_line
		for idx, line in ipairs(lines) do
			if line:find("func (h *PostHandler) CreatePost", 1, true) then
				cursor_line = idx + 2
				break
			end
		end
		vim.api.nvim_win_set_cursor(0, { cursor_line, 0 })

		local original = gin_adapter.get_current_route
		local pending
		rawset(gin_adapter, "get_current_route", function(_, _, _, callback)
			pending = callback
		end)
		local ok, result = pcall(engine.generate_current, { bufnr = buf, confirm = false })
		rawset(gin_adapter, "get_current_route", original)
		assert.is_true(ok, result)
		assert.is_nil(result)
		assert.is_not_nil(pending)
		vim.api.nvim_buf_set_lines(buf, 0, 0, false, { "// changed while waiting" })
		pending({}, nil)
		local joined = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
		assert.is_nil(joined:find("CreatePost godoc", 1, true))
		vim.api.nvim_buf_delete(buf, { force = true })
	end)

	it("generates docs, updates existing docs, and validates in an open Go buffer", function()
		local post_file = fixture_root .. "/handlers/post.go"
		local orig_lines = vim.fn.readfile(post_file)

		local buf = vim.api.nvim_create_buf(false, true)
		vim.api.nvim_buf_set_name(buf, post_file)
		vim.bo[buf].filetype = "go"
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, orig_lines)
		vim.api.nvim_set_current_buf(buf)

		-- Position cursor inside CreatePost
		local create_line
		for idx, l in ipairs(orig_lines) do
			if l:find("func (h *PostHandler) CreatePost", 1, true) then
				create_line = idx + 2
				break
			end
		end
		create_line = require_value(create_line)
		vim.api.nvim_win_set_cursor(0, { create_line, 0 })

		local res = require_value(engine.generate_current({
			bufnr = buf,
			confirm = false,
		}))
		assert.is_true(res.applied)

		local new_lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
		local joined = table.concat(new_lines, "\n")
		assert(joined:find("// CreatePost godoc", 1, true) ~= nil)
		assert(joined:find("@Router       /api/v1/posts [post]", 1, true) ~= nil)

		-- Now validate the newly generated doc block at cursor
		local diags = engine.validate_current({
			bufnr = buf,
			line = create_line + #res.lines,
			silent = true,
			publish_diagnostics = false,
		})
		assert.are.equal(0, #diags)

		-- Update DeletePost in the same buffer and verify validation becomes clean
		local delete_line
		for idx, l in ipairs(new_lines) do
			if l:find("func (h *PostHandler) DeletePost", 1, true) then
				delete_line = idx + 1
				break
			end
		end
		delete_line = require_value(delete_line)
		local upd = require_value(engine.update_current({
			bufnr = buf,
			line = delete_line,
			confirm = false,
		}))
		assert.is_true(upd.applied)

		local updated_buf_lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
		local updated_joined = table.concat(updated_buf_lines, "\n")
		assert(updated_joined:find("Manually written delete summary", 1, true) ~= nil)
		assert(updated_joined:find("@Router       /api/v1/posts/{id} [delete]", 1, true) ~= nil)

		-- Discover all project endpoints
		local endpoints = engine.discover_project({
			bufnr = buf,
			silent = true,
		})
		assert.are.equal(3, #endpoints)

		vim.api.nvim_buf_delete(buf, { force = true })
	end)
end)
