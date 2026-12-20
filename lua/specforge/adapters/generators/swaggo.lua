---Swaggo generator adapter assembled from focused parsing, rendering, and validation modules.
local parser = require("specforge.adapters.generators.swaggo.parse")
local renderer = require("specforge.adapters.generators.swaggo.render")
local validator = require("specforge.adapters.generators.swaggo.validate")

return {
	name = "swaggo",
	languages = { "go" },
	frameworks = { "gin" },
	parse_existing = parser.parse,
	generate = renderer.generate,
	update = renderer.update,
	validate = validator.validate,
}
