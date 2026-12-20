local source_path = debug.getinfo(1, "S").source:sub(2)
local root = vim.fs.normalize(vim.fn.fnamemodify(source_path, ":p:h:h")):gsub("/$", "")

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

return {
	root = root,
	fixture_root = root .. "/tests/fixtures/social_app",
	axum_fixture_root = root .. "/tests/fixtures/axum_app",
	specforge = require("specforge"),
	endpoint_mod = require("specforge.core.endpoint"),
	contracts = require("specforge.adapters.contracts"),
	config_mod = require("specforge.config"),
	project_mod = require("specforge.project"),
	go_adapter = require("specforge.adapters.languages.go"),
	rust_adapter = require("specforge.adapters.languages.rust"),
	gin_adapter = require("specforge.adapters.frameworks.gin"),
	axum_adapter = require("specforge.adapters.frameworks.axum"),
	swaggo = require("specforge.adapters.generators.swaggo"),
	utoipa = require("specforge.adapters.generators.utoipa"),
	discovery = require("specforge.core.discovery"),
	inference = require("specforge.core.inference"),
	validation = require("specforge.core.validation"),
	engine = require("specforge.core.engine"),
	common = require("specforge.adapters.common"),
	endpoint_picker = require("specforge.ui.picker"),
	require_value = require_value,
	open_file = open_file,
	assert_adapter_contract = dofile(root .. "/tests/adapter_contract.lua"),
	adapter_suite = dofile(root .. "/tests/adapter_suite.lua"),
}
