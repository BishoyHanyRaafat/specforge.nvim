local root = vim.fs.normalize(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")):gsub("/$", "")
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

require("specforge").setup({ ui = { confirm = false } })
package.loaded.specforge_test_support = dofile(root .. "/tests/test_support.lua")

local function list_specs(directory)
	local paths = {}
	for name, kind in vim.fs.dir(root .. "/" .. directory) do
		if kind == "file" and name:sub(-9) == "_spec.lua" then
			paths[#paths + 1] = directory .. "/" .. name
		end
	end
	table.sort(paths)
	return paths
end

local spec_count = 0
for _, directory in ipairs({ "tests/specs", "tests/adapters", "tests/generators" }) do
	for _, spec in ipairs(list_specs(directory)) do
		spec_count = spec_count + 1
		dofile(root .. "/" .. spec)
	end
end

if spec_count == 0 then
	error("No Specforge test specs were found")
end
