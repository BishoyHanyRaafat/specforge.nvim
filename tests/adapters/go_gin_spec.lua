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

describe("Go Language Adapter & Parser", function()
	it("parses functions, receivers, structs, and existing godoc blocks", function()
		local fns = go_adapter.list_functions(fixture_root)
		assert.are.equal(7, #fns)

		assert.are.equal("CreatePost", fns[2].name)
		assert.are.equal("*PostHandler", fns[2].receiver)
		assert.are.equal("c", fns[2].params[1].name)
		assert.are.equal("*gin.Context", fns[2].params[1].type)

		assert.are.equal("DeletePost", fns[4].name)
		assert.is_not_nil(fns[4].existing_doc_start)
		assert.is_not_nil(fns[4].existing_doc_lines)
	end)

	it("resolves local and cross-package Go struct types", function()
		local post_file = fixture_root .. "/handlers/post.go"
		local req_type = go_adapter.get_type_info(fixture_root, "CreatePostRequest", post_file)
		assert.is_not_nil(req_type)
		---@cast req_type SpecforgeTypeInfo
		assert.are.equal("struct", req_type.kind)
		assert.are.equal("Title", req_type.fields[1].name)
		assert.are.equal("required", req_type.fields[1].tags.binding)

		local err_type = go_adapter.get_type_info(fixture_root, "common.ErrorResponse", post_file)
		assert.is_not_nil(err_type)
		---@cast err_type SpecforgeTypeInfo
		assert.are.equal("ErrorResponse", err_type.name)
		assert.are.equal("common", err_type.pkg)

		assert.is_nil(go_adapter.get_type_info(fixture_root, "NonExistentStruct", post_file))
	end)
end)

describe("Gin Framework Adapter", function()
	it("returns current routes through the callback and falls back without LSP", function()
		local proj = project_mod.detect(fixture_root)
		local fns = go_adapter.list_functions(fixture_root)
		local called, routes, err = false, nil, nil
		gin_adapter.get_current_route(fns[2], proj, common, function(result, result_err)
			called, routes, err = true, result, result_err
		end)
		assert.is_true(called)
		assert.is_nil(err)
		routes = require_value(routes)
		assert.is_true(#routes > 0)
		assert.are.equal("CreatePost", routes[1].handler_name)
		local source_buf = vim.fn.bufnr(fns[2].file)
		if source_buf > 0 and vim.api.nvim_buf_is_valid(source_buf) then
			vim.api.nvim_buf_delete(source_buf, { force = true })
		end
	end)

	it("uses LSP references to scope its asynchronous route scan", function()
		local proj = project_mod.detect(fixture_root)
		local fn
		for _, item in ipairs(go_adapter.list_functions(fixture_root)) do
			if item.name == "CreatePost" then
				fn = item
				break
			end
		end
		fn = require_value(fn)

		local original = common.lsp.find_references
		rawset(common.lsp, "find_references", function(_, callback)
			callback({ { file = fixture_root .. "/router/router.go", line = 20 } })
			return 1
		end)
		local called, routes, err = false, nil, nil
		gin_adapter.get_current_route(fn, proj, common, function(found, lookup_err)
			called, routes, err = true, found, lookup_err
		end)
		rawset(common.lsp, "find_references", original)

		assert.is_true(called)
		assert.is_nil(err)
		routes = require_value(routes)
		assert.are.equal(1, #routes)
		assert.are.equal("/api/v1/posts", routes[1].path)
		local source_buf = vim.fn.bufnr(fn.file)
		if source_buf > 0 and vim.api.nvim_buf_is_valid(source_buf) then
			vim.api.nvim_buf_delete(source_buf, { force = true })
		end
	end)

	it("discovers nested groups, middlewares, and helper-registered routes", function()
		local proj = project_mod.detect(fixture_root)
		local routes = gin_adapter.discover_routes(proj, common, go_adapter)

		local by_handler = {}
		for _, r in ipairs(routes) do
			by_handler[r.handler_name] = r
		end

		assert.is_not_nil(by_handler.CreatePost)
		assert.are.equal("POST", by_handler.CreatePost.method)
		assert.are.equal("/api/v1/posts", by_handler.CreatePost.path)
		assert.are.same({ "AuthRequired" }, by_handler.CreatePost.middlewares)

		assert.is_not_nil(by_handler.GetPost)
		assert.are.equal("GET", by_handler.GetPost.method)
		assert.are.equal("/api/v1/posts/{id}", by_handler.GetPost.path)

		assert.is_not_nil(by_handler.DeletePost)
		assert.are.equal("DELETE", by_handler.DeletePost.method)
		assert.are.equal("/api/v1/posts/{id}", by_handler.DeletePost.path)
	end)

	it("analyzes request bindings, path/query params, and JSON responses", function()
		local proj = project_mod.detect(fixture_root)
		local fns = go_adapter.list_functions(fixture_root)

		-- CreatePost
		local create_analysis = gin_adapter.analyze_handler(fns[2], proj, go_adapter)
		assert.is_true(create_analysis.is_handler)
		assert.is_not_nil(create_analysis.request_body)
		assert.are.equal("CreatePostRequest", create_analysis.request_body.type_name)
		assert.are.equal("application/json", create_analysis.request_body.content_type)

		local resp_by_code = {}
		for _, r in ipairs(create_analysis.responses) do
			resp_by_code[r.status_code] = r
		end
		assert.is_not_nil(resp_by_code[201])
		assert.are.equal("PostResponse", resp_by_code[201].type_name)
		assert.is_not_nil(resp_by_code[400])
		assert.are.equal("common.ErrorResponse", resp_by_code[400].type_name)

		-- GetPost
		local get_analysis = gin_adapter.analyze_handler(fns[3], proj, go_adapter)
		assert.are.equal(2, #get_analysis.parameters)
		assert.are.equal("id", get_analysis.parameters[1].name)
		assert.are.equal("path", get_analysis.parameters[1].location)
		assert.are.equal("include_comments", get_analysis.parameters[2].name)
		assert.are.equal("query", get_analysis.parameters[2].location)
		assert.are.equal("false", get_analysis.parameters[2].default)
	end)
end)
