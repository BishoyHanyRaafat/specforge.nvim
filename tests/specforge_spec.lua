local root = vim.fs.normalize(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")):gsub("/$", "")

local fixture_root = root .. "/tests/fixtures/social_app"
local axum_fixture_root = root .. "/tests/fixtures/axum_app"
local lazy_path = vim.fn.stdpath("data") .. "/lazy"
local rust_parser = lazy_path .. "/nvim-treesitter/parser/rust.so"
if vim.fn.filereadable(rust_parser) == 1 and vim.treesitter.language.add then
	pcall(vim.treesitter.language.add, "rust", { path = rust_parser })
end
vim.api.nvim_set_option_value(
	"runtimepath",
	table.concat({
		root,
		lazy_path .. "/nui.nvim",
		lazy_path .. "/nvim-treesitter",
		vim.fn.stdpath("data") .. "/site",
		vim.o.runtimepath,
	}, ","),
	{}
)

local specforge = require("specforge")
local endpoint_mod = require("specforge.core.endpoint")
local contracts = require("specforge.adapters.contracts")
local config_mod = require("specforge.config")
local project_mod = require("specforge.project")
local go_adapter = require("specforge.adapters.languages.go")
local rust_adapter = require("specforge.adapters.languages.rust")
local gin_adapter = require("specforge.adapters.frameworks.gin")
local axum_adapter = require("specforge.adapters.frameworks.axum")
local swaggo = require("specforge.adapters.generators.swaggo")
local utoipa = require("specforge.adapters.generators.utoipa")
local discovery = require("specforge.core.discovery")
local inference = require("specforge.core.inference")
local validation = require("specforge.core.validation")
local engine = require("specforge.core.engine")
local common = require("specforge.adapters.common")
local assert_adapter_contract = dofile(root .. "/tests/adapter_contract.lua")
local adapter_suite = dofile(root .. "/tests/adapter_suite.lua")
local endpoint_picker = require("specforge.ui.picker")

---@generic T
---@param value T|nil
---@return T
local function require_value(value)
	if value == nil then
		error("Expected a value")
	end
	return value
end

local function open_file(path, mode)
	local file, err = io.open(path, mode)
	if not file then
		error("Unable to open " .. path .. ": " .. tostring(err))
	end
	return file
end

specforge.setup({
	ui = { confirm = false },
})

describe("Endpoint Data Model", function()
	it("normalizes framework path params and extracts param names", function()
		assert.are.equal("/posts/{id}", endpoint_mod.normalize_path("/posts/:id"))
		assert.are.equal("/files/{filepath}", endpoint_mod.normalize_path("/files/*filepath"))
		assert.are.equal("/api/v1/posts", endpoint_mod.normalize_path("/api/v1//posts/"))
		assert.are.same({ "org_id", "id" }, endpoint_mod.extract_path_params("/orgs/:org_id/posts/:id"))
	end)

	it("merges inferred fields respecting source priority and prefer_code", function()
		local ast_val = endpoint_mod.inferred("GET", "framework", 0.95)
		local doc_val = endpoint_mod.inferred("POST", "existing_doc", 1.0)
		local user_val = endpoint_mod.inferred("PUT", "user", 1.0)

		-- Normal merge: existing_doc > framework
		local merged = endpoint_mod.merge_field(ast_val, doc_val)
		assert.are.equal("POST", merged.value)

		-- Synchronization merge: prefer_code overrides stale existing_doc
		local synced = endpoint_mod.merge_field(doc_val, ast_val, { prefer_code = true })
		assert.are.equal("GET", synced.value)

		-- User overrides everything
		local with_user = endpoint_mod.merge_field(doc_val, user_val)
		assert.are.equal("PUT", with_user.value)
	end)

	it("identifies missing fields cleanly", function()
		local ep = endpoint_mod.new({ metadata = { handler = "CreatePost" } })
		local missing = endpoint_mod.missing_fields(ep)
		local keys = {}
		for _, m in ipairs(missing) do
			keys[m.key] = true
		end
		assert.is_true(keys.method)
		assert.is_true(keys.path)
		assert.is_true(keys.summary)
		assert.is_true(keys.success_response)
	end)
end)

describe("Reusable adapter fixture suite", function()
	it("checks config, routes, current-route lookup, analysis, and generator flow", function()
		local result = adapter_suite.run({
			project_root = fixture_root,
			expected_types = { "CreatePostRequest", "common.ErrorResponse" },
			expected_routes = {
				{ method = "POST", path = "/api/v1/posts", handler_name = "CreatePost" },
				{ method = "GET", path = "/api/v1/posts/{id}", handler_name = "GetPost" },
				{ method = "DELETE", path = "/api/v1/posts/{id}", handler_name = "DeletePost" },
			},
		})
		assert.are.equal(3, result.checked_handlers)
		assert.are.equal(3, #result.routes)
	end)

	it("runs against a Rust and Axum fixture", function()
		local result = adapter_suite.run({
			project_root = axum_fixture_root,
			expected_types = { "NewUser", "User" },
			expected_routes = {
				{ method = "GET", path = "/users", handler_name = "list_users" },
				{ method = "POST", path = "/users", handler_name = "create_user" },
				{ method = "GET", path = "/api/health", handler_name = "health" },
			},
		})
		assert.are.equal(3, result.checked_handlers)
	end)
end)

describe("Health check", function()
	it("runs without an active checkhealth buffer", function()
		local ok, err = pcall(require("specforge.health").check)
		assert.is_true(ok, err)
	end)
end)

describe("Endpoint picker", function()
	it("shows an explicit empty state when no routes are discovered", function()
		local preview = require("specforge.ui.preview")
		local original = preview.show_text
		local shown_title, shown_lines
		rawset(preview, "show_text", function(title, lines)
			shown_title, shown_lines = title, lines
		end)

		endpoint_picker.show_endpoints({}, {})
		rawset(preview, "show_text", original)

		assert.are.equal("Specforge Endpoints", shown_title)
		assert.are.same({ "No endpoints found." }, shown_lines)
	end)
end)

describe("Adapter Contracts", function()
	it("validates required methods and fields on registration", function()
		assert.has_error(function()
			---@diagnostic disable-next-line: missing-fields
			contracts.register_language({ name = "broken" })
		end)
		assert.has_error(function()
			---@diagnostic disable-next-line: missing-fields
			contracts.register_framework({ name = "broken_fw" })
		end)
		assert.has_error(function()
			---@diagnostic disable-next-line: missing-fields
			contracts.register_generator({ name = "broken_gen", languages = { "go" } })
		end)
	end)

	it("has go, gin, and swaggo registered", function()
		assert.is_not_nil(contracts.get_language("go"))
		assert.is_not_nil(contracts.get_framework("gin"))
		assert.is_not_nil(contracts.get_generator("swaggo"))
	end)

	it("exposes reusable shape and capability validation", function()
		assert_adapter_contract("framework", gin_adapter)
		local invalid, invalid_err = contracts.validate("framework", {
			name = "broken",
			language = "go",
			capabilities = { current_route = true, route_discovery = true },
			supports = function()
				return true
			end,
			get_current_route = function() end,
			analyze_handler = function() end,
		})
		assert.is_false(invalid)
		assert.is_not_nil(invalid_err)
	end)

	it("checks generator framework and language compatibility declarations", function()
		local valid, err = contracts.validate("generator", swaggo)
		assert.is_true(valid, err)
		assert.are.same({ "gin" }, swaggo.frameworks)
	end)

	it("rejects project discovery when a framework omits that capability", function()
		local proj = project_mod.detect(fixture_root)
		---@diagnostic disable-next-line: missing-fields
		local endpoints, err = discovery.discover_all(proj, go_adapter, {
			name = "current_only",
			capabilities = { current_route = true, route_discovery = false },
		}, swaggo)
		assert.is_nil(endpoints)
		local message = require_value(err)
		assert(message:find("does not support project route discovery", 1, true) ~= nil)
	end)
end)

describe("Config & Project Detection", function()
	it("detects project root from handler file and loads .specforge.json", function()
		local proj = project_mod.detect(fixture_root .. "/handlers/post.go")
		assert.are.equal(fixture_root, proj.root)
		assert.are.equal("go", proj.config.language)
		assert.are.equal("gin", proj.config.framework)
		assert.are.equal("swaggo", proj.config.generator)
		assert.are.equal("Post management", proj.config.tags.Posts)
	end)

	it("supports non-executable .specforge.json config", function()
		local tmpdir = vim.fn.tempname()
		vim.fn.mkdir(tmpdir, "p")
		local json_path = tmpdir .. "/.specforge.json"
		local fh = open_file(json_path, "w")
		fh:write('{"language":"go","framework":"gin","defaults":{"accept":"json"}}')
		fh:close()

		local cfg, src = config_mod.resolve(tmpdir)
		assert.are.equal(json_path, src)
		assert.are.equal("gin", cfg.framework)
		vim.fn.delete(tmpdir, "rf")
	end)

	it("ignores executable Lua project config", function()
		local tmpdir = vim.fn.tempname()
		vim.fn.mkdir(tmpdir, "p")
		local lua_path = tmpdir .. "/.specforge.lua"
		local fh = open_file(lua_path, "w")
		fh:write('return { framework = "unsafe" }')
		fh:close()
		local cfg, src = config_mod.resolve(tmpdir)
		assert.is_nil(src)
		assert.is_nil(cfg.framework)
		vim.fn.delete(tmpdir, "rf")
	end)

	it("returns a useful error for malformed JSON config", function()
		local tmpdir = vim.fn.tempname()
		vim.fn.mkdir(tmpdir, "p")
		local fh = open_file(tmpdir .. "/.specforge.json", "w")
		fh:write("{ invalid json")
		fh:close()
		local _, source, err = config_mod.resolve(tmpdir)
		assert.is_nil(source)
		local message = require_value(err)
		assert(message:find("Failed to parse", 1, true) ~= nil)
		vim.fn.delete(tmpdir, "rf")
	end)
end)

describe("Common adapter API", function()
	it("provides source, Tree-sitter, and token helpers through namespaces", function()
		local source = require_value(common.source.open_source(fixture_root .. "/handlers/post.go"))
		local root_node, parse_err = common.ts.parse(source, "go")
		assert.is_not_nil(root_node, parse_err)
		assert.are.same({ '"/posts"', "AuthRequired" }, common.text.split_args('"/posts", AuthRequired'))
		assert.are.equal("posts", common.text.trim("  posts\t"))
	end)

	it("reports an unavailable LSP client through the callback", function()
		local buf = vim.api.nvim_create_buf(false, true)
		local called, err = false, nil
		common.lsp.find_references(
			{ bufnr = buf, position = { line = 0, character = 0 }, client_name = "missing-client" },
			function(_, request_err)
				called, err = true, request_err
			end
		)
		assert.is_true(called)
		assert.is_not_nil(err)
		vim.api.nvim_buf_delete(buf, { force = true })
	end)

	it("keeps Go and Swaggo structured parsing out of Lua pattern APIs", function()
		local paths = {
			root .. "/lua/specforge/adapters/languages/go.lua",
			root .. "/lua/specforge/adapters/common/adapter.lua",
			root .. "/lua/specforge/adapters/generators/swaggo/parse.lua",
			root .. "/lua/specforge/adapters/generators/swaggo/render.lua",
			root .. "/lua/specforge/adapters/generators/swaggo/validate.lua",
		}
		for _, path in ipairs(paths) do
			local file = open_file(path, "r")
			local source_text = file:read("*a")
			file:close()
			assert.is_nil(source_text:find(":match(", 1, true), path .. " uses Lua pattern matching")
			assert.is_nil(source_text:find(":gmatch(", 1, true), path .. " uses Lua pattern matching")
			assert.is_nil(source_text:find(":gsub(", 1, true), path .. " uses Lua pattern matching")
		end
	end)
end)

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

describe("Rust Language and Axum Framework", function()
	it("parses Rust handlers and infers Axum JSON extractors and responses", function()
		local functions = rust_adapter.list_functions(axum_fixture_root)
		local by_name = {}
		for _, fn in ipairs(functions) do
			by_name[fn.name] = fn
		end
		assert.is_not_nil(by_name.create_user)
		assert.are.equal("payload", by_name.create_user.params[1].name)
		assert.are.equal("Json<NewUser>", by_name.create_user.params[1].type)
		assert.are.equal("Json<User>", by_name.create_user.returns[1])

		local proj = project_mod.detect(axum_fixture_root)
		local analysis = axum_adapter.analyze_handler(by_name.create_user, proj, rust_adapter)
		assert.is_true(analysis.is_handler)
		assert.are.equal("NewUser", analysis.request_body.type_name)
		assert.are.equal("application/json", analysis.request_body.content_type)
		assert.are.equal("User", analysis.responses[1].type_name)
		local request_type = require_value(rust_adapter.get_type_info(proj.root, "NewUser", by_name.create_user.file))
		assert.are.equal("name", request_type.fields[1].name)
		assert.are.equal("String", request_type.fields[1].type)
	end)

	it("registers the Axum and utoipa adapter contracts", function()
		assert_adapter_contract("language", rust_adapter)
		assert_adapter_contract("framework", axum_adapter)
		assert_adapter_contract("generator", utoipa)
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

describe("Swaggo Generator, Update & Validation", function()
	it("parses annotation fields, multiline descriptions, and custom tags", function()
		local parsed = require_value(swaggo.parse_existing({
			"// GetPost godoc",
			"// @Description Read a post",
			"// Keep the full response envelope.",
			"// @Tags Posts, Moderation",
			'// @Param id path string true "Post identifier"',
			'// @Success 200 {object} PostResponse "Post details"',
			"// @Router /posts/{id} [GET]",
			"// @x-audit custom",
		}))
		assert.are.equal("Read a post\nKeep the full response envelope.", parsed.description)
		assert.are.same({ "Posts", "Moderation" }, parsed.tags)
		assert.are.equal("Post identifier", parsed.parameters[1].description)
		assert.are.equal("PostResponse", parsed.responses[1].type_name)
		assert.are.equal("get", parsed.method)
		assert.are.same({ "@x-audit custom" }, parsed.extra_lines)
	end)

	it("generates full Swaggo annotations from inferred endpoint", function()
		local proj = project_mod.detect(fixture_root)
		local fns = go_adapter.list_functions(fixture_root)
		local routes = gin_adapter.discover_routes(proj, common, go_adapter)
		local route = discovery.match_route_to_handler(fns[2], routes)

		local ep = inference.build_endpoint({
			fn_info = fns[2],
			route = route,
			project = proj,
			lang_adapter = go_adapter,
			fw_adapter = gin_adapter,
			gen_adapter = swaggo,
			mode = "generate",
		})

		local generated = swaggo.generate(ep, proj.config)
		local joined = table.concat(generated, "\n")

		assert(joined:find("// CreatePost godoc", 1, true) ~= nil)
		assert(joined:find("@Tags         Posts", 1, true) ~= nil)
		assert(joined:find("CreatePostRequest", 1, true) ~= nil)
		assert(joined:find("@Success      201 {object} PostResponse", 1, true) ~= nil)
		assert(joined:find("@Failure      400 {object} common.ErrorResponse", 1, true) ~= nil)
		assert(joined:find("@Security     BearerAuth", 1, true) ~= nil)
		assert(joined:find("@Router       /api/v1/posts [post]", 1, true) ~= nil)
	end)

	it("updates stale @Router while preserving manual @Summary, @Description, and @Tags", function()
		local proj = project_mod.detect(fixture_root)
		local fns = go_adapter.list_functions(fixture_root)
		local delete_fn = fns[4]
		local routes = gin_adapter.discover_routes(proj, common, go_adapter)
		local route = discovery.match_route_to_handler(delete_fn, routes)

		local ep = inference.build_endpoint({
			fn_info = delete_fn,
			route = route,
			project = proj,
			lang_adapter = go_adapter,
			fw_adapter = gin_adapter,
			gen_adapter = swaggo,
			mode = "update",
		})

		local updated = swaggo.update(ep, delete_fn.existing_doc_lines, proj.config)
		local joined = table.concat(updated, "\n")

		assert(joined:find("Manually written delete summary", 1, true) ~= nil)
		assert(joined:find("Soft deletes a post by ID", 1, true) ~= nil)
		assert(joined:find("@Tags         Posts, Moderation", 1, true) ~= nil)
		assert(joined:find('"Custom post ID desc"', 1, true) ~= nil)
		assert(joined:find("@Router       /api/v1/posts/{id} [delete]", 1, true) ~= nil)
		assert.are.same(updated, swaggo.update(ep, updated, proj.config))
	end)

	it("validates stale router and unknown struct types", function()
		local proj = project_mod.detect(fixture_root)
		local fns = go_adapter.list_functions(fixture_root)
		local delete_fn = fns[4]
		local routes = gin_adapter.discover_routes(proj, common, go_adapter)
		local route = discovery.match_route_to_handler(delete_fn, routes)

		local ep = inference.build_endpoint({
			fn_info = delete_fn,
			route = route,
			project = proj,
			lang_adapter = go_adapter,
			fw_adapter = gin_adapter,
			gen_adapter = swaggo,
			mode = "validate",
		})

		local diags = validation.validate_handler(ep, delete_fn, swaggo, go_adapter, proj)
		local codes = {}
		for _, d in ipairs(diags) do
			codes[d.code] = true
		end
		assert.is_true(codes.STALE_ROUTER)
	end)

	it("detects unknown types and duplicate tags during validation", function()
		local proj = project_mod.detect(fixture_root)
		local ep = endpoint_mod.new({
			method = endpoint_mod.inferred("GET", "framework", 0.95),
			path = endpoint_mod.inferred("/api/v1/posts/{id}", "framework", 0.95),
			metadata = {
				language = "go",
				framework = "gin",
				generator = "swaggo",
				handler = "GetPost",
				file = fixture_root .. "/handlers/post.go",
			},
		})
		local bad_doc = {
			"// GetPost godoc",
			"// @Summary First summary",
			"// @Summary Duplicate summary",
			'// @Param id path string true "ID"',
			"// @Success 200 {object} MissingResponseStruct",
			"// @Router /api/v1/posts/{id} [get]",
		}
		local diags = swaggo.validate(ep, bad_doc, go_adapter, proj)
		local codes = {}
		for _, d in ipairs(diags) do
			codes[d.code] = true
		end
		assert.is_true(codes.DUPLICATE_TAG)
		assert.is_true(codes.UNKNOWN_TYPE)
	end)
end)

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
