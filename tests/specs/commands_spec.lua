local commands = require("specforge.commands")

local DEFAULTS = {
	enabled = true,
	generate = "<leader>spg",
	update = "<leader>spu",
	validate = "<leader>spv",
	discover = "<leader>spd",
}

local function with_keymap_stubs(which_key, fn)
	local original_set = vim.keymap.set
	local original_loaded = package.loaded["which-key"]
	local original_preload = package.preload["which-key"]
	local maps = {}
	vim.keymap.set = function(mode, lhs, rhs, opts)
		maps[#maps + 1] = { mode = mode, lhs = lhs, rhs = rhs, opts = opts }
	end
	package.loaded["which-key"] = which_key
	package.preload["which-key"] = function()
		if which_key == false then
			error("which-key is not installed")
		end
		return which_key
	end

	local ok, err = pcall(fn, maps)
	vim.keymap.set = original_set
	package.loaded["which-key"] = original_loaded
	package.preload["which-key"] = original_preload
	assert.is_true(ok, err)
end

describe("Specforge keymaps", function()
	it("adds a which-key group for enabled default mappings", function()
		local added
		with_keymap_stubs({
			add = function(spec)
				added = spec
			end,
		}, function(maps)
			commands.register_keymaps({ keymaps = DEFAULTS })
			assert.are.equal(4, #maps)
			assert.are.equal("<leader>spg", maps[1].lhs)
			assert.are.same({ { "<leader>sp", group = "Specforge" } }, added)
		end)
	end)

	it("does not add the group for custom mappings", function()
		local added
		local custom = vim.deepcopy(DEFAULTS)
		custom.generate = "<leader>xx"
		with_keymap_stubs({
			add = function(spec)
				added = spec
			end,
		}, function()
			commands.register_keymaps({ keymaps = custom })
			assert.is_nil(added)
		end)
	end)

	it("works when which-key is not installed", function()
		with_keymap_stubs(false, function(maps)
			commands.register_keymaps({ keymaps = DEFAULTS })
			assert.are.equal(4, #maps)
		end)
	end)
end)
