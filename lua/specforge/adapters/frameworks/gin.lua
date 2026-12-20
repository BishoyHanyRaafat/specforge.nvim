local common = require("specforge.adapters.common")
local routes = require("specforge.adapters.frameworks.gin.routes")
local analysis = require("specforge.adapters.frameworks.gin.analysis")

local M = {
	name = "gin",
	language = "go",
	capabilities = { current_route = true, route_discovery = true },
}

---@param ctx table
---@param proj SpecforgeProject
---@return boolean
function M.supports(ctx, proj)
	local root = proj and proj.root or (ctx.project and ctx.project.root)

	if root then
		local gomod = common.source.read_file(root .. "/go.mod")
		if gomod and gomod:find("github.com/gin-gonic/gin", 1, true) then
			return true
		end
	end

	if ctx.lines then
		local text = table.concat(ctx.lines, "\n")
		return text:find("gin.Context", 1, true) ~= nil or text:find("github.com/gin-gonic/gin", 1, true) ~= nil
	end

	return false
end

---Discover Gin routes across a Go project, including propagated helper groups.
---@param proj SpecforgeProject Project to scan.
---@param common_api table Shared source and project helpers.
---@param lang_adapter SpecforgeLanguageAdapter Language adapter used for helper registrations.
---@return SpecforgeRouteInfo[] routes
---@return string|nil err
function M.discover_routes(proj, common_api, lang_adapter)
	return routes.discover_routes(proj, common_api, lang_adapter)
end

---Analyze a Gin handler's inputs and responses.
---@param fn_info SpecforgeFunctionInfo Handler metadata.
---@param proj SpecforgeProject Project configuration and type lookup context.
---@param lang_adapter SpecforgeLanguageAdapter Language adapter used for request type lookup.
---@return SpecforgeHandlerAnalysis
function M.analyze_handler(fn_info, proj, lang_adapter)
	return analysis.analyze_handler(fn_info, proj, lang_adapter)
end

---Find every Gin route registered for a function using LSP references and project scanning.
---@param fn_info SpecforgeFunctionInfo Current function declaration.
---@param proj SpecforgeProject Project containing route registrations.
---@param common_api table Shared source, Tree-sitter, and LSP services.
---@param callback fun(routes: SpecforgeRouteInfo[], err?: string) Called once with matching routes or an error.
---@return integer|nil request_id
function M.get_current_route(fn_info, proj, common_api, callback)
	return routes.get_current_route(fn_info, proj, common_api, callback)
end

return M
