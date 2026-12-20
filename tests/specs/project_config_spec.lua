local context = require("specforge.context")
local specforge = require("specforge")

local SCHEMA_URL =
	"https://raw.githubusercontent.com/BishoyHanyRaafat/specforge.nvim/main/schemas/specforge.schema.json"

local function with_context(ctx, fn)
	local original_context = context.from_buffer
	local original_notify = vim.notify
	context.from_buffer = function()
		return ctx
	end
	vim.notify = function() end

	local ok, err = xpcall(fn, debug.traceback)
	context.from_buffer = original_context
	vim.notify = original_notify
	assert.is_true(ok, err)
end

local function make_project()
	local root = vim.fn.tempname() .. "-specforge"
	vim.fn.mkdir(root, "p")
	return root
end

local function project_context(root, file, lines)
	return {
		bufnr = vim.api.nvim_get_current_buf(),
		file = file,
		filetype = file:match("%.go$") and "go" or "text",
		lines = lines or {},
		project = { root = root, config = {} },
	}
end

describe("Project config initialization", function()
	it("writes the schema URL and detected adapter names", function()
		local root = make_project()
		local mod, open_err = io.open(root .. "/go.mod", "w")
		assert.is_not_nil(mod, open_err)
		mod:write("module example.com/app\n\nrequire github.com/gin-gonic/gin v1.10.0\n")
		mod:close()

		with_context(project_context(root, root .. "/main.go", { "package main" }), function()
			vim.cmd("SpecforgeInit")
			local path = root .. "/.specforge.json"
			assert.are.equal(1, vim.fn.filereadable(path))
			local decoded = vim.json.decode(table.concat(vim.fn.readfile(path), "\n"))
			assert.are.equal(SCHEMA_URL, decoded["$schema"])
			assert.are.equal("go", decoded.language)
			assert.are.equal("gin", decoded.framework)
			assert.are.equal("swaggo", decoded.generator)
		end)

		vim.fn.delete(root, "rf")
	end)

	it("does not replace an existing project config", function()
		local root = make_project()
		local path = root .. "/.specforge.json"
		local original = '{"language":"custom"}'
		vim.fn.writefile({ original }, path)

		with_context(project_context(root, root .. "/main.go"), function()
			local created, err = specforge.init_project()
			assert.is_nil(created)
			assert(err:find("already exists", 1, true) ~= nil)
			assert.are.equal(original, table.concat(vim.fn.readfile(path), "\n"))
		end)

		vim.fn.delete(root, "rf")
	end)

	it("reports when it cannot detect a compatible adapter set", function()
		local root = make_project()
		with_context(project_context(root, root .. "/notes.txt", {}), function()
			local created, err = specforge.init_project()
			assert.is_nil(created)
			assert(err:find("Unable to detect a compatible", 1, true) ~= nil)
			assert.are.equal(0, vim.fn.filereadable(root .. "/.specforge.json"))
		end)
		vim.fn.delete(root, "rf")
	end)
end)
