---Reusable contract assertion for plugin authors testing Specforge adapters.
local contracts = require("specforge.adapters.contracts")

---Assert that an adapter declaration is complete and compatible with the registry.
---@param kind "language"|"framework"|"generator" Adapter category.
---@param adapter table Adapter implementation to verify.
---@return nil
return function(kind, adapter)
	local valid, err = contracts.validate(kind, adapter)
	assert(valid, err)
end
