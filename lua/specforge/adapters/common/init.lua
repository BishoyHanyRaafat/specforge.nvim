---Shared, language-neutral services used by Specforge adapters.
---Language and framework interpretation belongs in the adapters themselves.
local M = {
	source = require("specforge.adapters.common.source"),
	ts = require("specforge.adapters.common.treesitter"),
	lsp = require("specforge.adapters.common.lsp"),
	text = require("specforge.adapters.common.text"),
	project = require("specforge.adapters.common.project"),
	adapter = require("specforge.adapters.common.adapter"),
}

return M
