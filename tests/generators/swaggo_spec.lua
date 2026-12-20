local T = require("specforge_test_support")
local fixture_root = T.fixture_root
local endpoint_mod = T.endpoint_mod
local project_mod = T.project_mod
local go_adapter = T.go_adapter
local gin_adapter = T.gin_adapter
local swaggo = T.swaggo
local discovery = T.discovery
local inference = T.inference
local validation = T.validation
local common = T.common
local require_value = T.require_value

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
