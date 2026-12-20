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
