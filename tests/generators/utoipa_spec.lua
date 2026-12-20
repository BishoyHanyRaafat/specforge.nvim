local T = require("specforge_test_support")
local fixture_root = T.axum_fixture_root
local axum_adapter = T.axum_adapter
local discovery = T.discovery
local inference = T.inference
local require_value = T.require_value
local rust_adapter = T.rust_adapter
local utoipa = T.utoipa

local function create_user_endpoint()
	local project = T.project_mod.detect(fixture_root)
	local handler
	for _, fn in ipairs(rust_adapter.list_functions(project.root)) do
		if fn.name == "create_user" then
			handler = fn
			break
		end
	end
	handler = require_value(handler)

	local routes = require_value(axum_adapter.discover_routes(project, T.common, rust_adapter))
	local route = require_value(discovery.match_route_to_handler(handler, routes))
	local endpoint = inference.build_endpoint({
		fn_info = handler,
		route = route,
		project = project,
		lang_adapter = rust_adapter,
		fw_adapter = axum_adapter,
		gen_adapter = utoipa,
		mode = "generate",
	})
	return endpoint, project
end

describe("utoipa Generator", function()
	it("parses a multiline path attribute and escaped strings", function()
		local parsed = require_value(utoipa.parse_existing({
			"#[utoipa::path(",
			"    post,",
			'    path = "/users",',
			'    summary = "Create \\"special\\" user",',
			'    description = "Creates a user",',
			")]",
		}))

		assert.are.equal("post", parsed.method)
		assert.are.equal("/users", parsed.path)
		assert.are.equal('Create "special" user', parsed.summary)
		assert.are.equal("Creates a user", parsed.description)
	end)

	it("generates and round-trips docs from Axum handler inference", function()
		local endpoint, project = create_user_endpoint()
		local generated = utoipa.generate(endpoint, project.config)
		local joined = table.concat(generated, "\n")

		assert(joined:find("    post,", 1, true) ~= nil)
		assert(joined:find('path = "/users"', 1, true) ~= nil)
		assert(joined:find("request_body = NewUser", 1, true) ~= nil)
		assert(joined:find("body = User", 1, true) ~= nil)
		assert.are.same({}, utoipa.validate(endpoint, generated, rust_adapter, project))
		assert.are.same(generated, utoipa.update(endpoint, generated, project.config))
	end)

	it("reports missing and stale route attributes", function()
		local endpoint, project = create_user_endpoint()
		local missing = utoipa.validate(endpoint, { "async fn create_user() {}" }, rust_adapter, project)
		assert.are.equal("MISSING_UTOIPA_PATH", missing[1].code)

		local stale = utoipa.validate(endpoint, {
			"#[utoipa::path(",
			"    get,",
			'    path = "/old-users",',
			")]",
		}, rust_adapter, project)
		assert.are.equal("STALE_ROUTE", stale[1].code)
	end)
end)
