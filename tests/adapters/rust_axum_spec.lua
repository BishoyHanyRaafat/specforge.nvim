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
