local contracts = require("specforge.adapters.contracts")
local context_mod = require("specforge.context")
local discovery = require("specforge.core.discovery")
local inference = require("specforge.core.inference")
local synchronization = require("specforge.core.synchronization")
local validation = require("specforge.core.validation")
local endpoint_mod = require("specforge.core.endpoint")
local preview_ui = require("specforge.ui.preview")

local M = {}

---@param ctx SpecforgeContext
---@return SpecforgeLanguageAdapter|nil, SpecforgeFrameworkAdapter|nil, SpecforgeGeneratorAdapter|nil, string|nil
local function resolve_adapters(ctx)
  local cfg = ctx.project.config or {}
  local registered = contracts.list_registered()

  local lang_name = cfg.language
  local lang_adapter
  if lang_name then
    lang_adapter = contracts.get_language(lang_name)
  else
    for _, name in ipairs(registered.languages) do
      local candidate = contracts.get_language(name)
      if candidate and candidate.supports(ctx) then
        lang_adapter = candidate
        break
      end
    end
  end
  if not lang_adapter then
    return nil, nil, nil, "No matching language adapter found for current buffer/project"
  end

  local fw_name = cfg.framework
  local fw_adapter
  if fw_name then
    fw_adapter = contracts.get_framework(fw_name)
  else
    for _, name in ipairs(registered.frameworks) do
      local candidate = contracts.get_framework(name)
      if candidate and candidate.language == lang_adapter.name and candidate.supports(ctx, ctx.project) then
        fw_adapter = candidate
        break
      end
    end
  end
  if not fw_adapter then
    return nil, nil, nil, "No matching framework adapter found for language '" .. lang_adapter.name .. "'"
  end

  local gen_name = cfg.generator
  local gen_adapter
  if gen_name then
    gen_adapter = contracts.get_generator(gen_name)
  else
    for _, name in ipairs(registered.generators) do
      local candidate = contracts.get_generator(name)
      if candidate and vim.tbl_contains(candidate.languages, lang_adapter.name) then
        gen_adapter = candidate
        break
      end
    end
  end
  if not gen_adapter then
    return nil, nil, nil, "No matching generator adapter found for language '" .. lang_adapter.name .. "'"
  end

  return lang_adapter, fw_adapter, gen_adapter, nil
end

---@param mode "generate"|"update"
---@param opts? table
---@return { endpoint: SpecforgeEndpoint, lines: string[], applied: boolean }|nil
local function run_doc_flow(mode, opts)
  opts = opts or {}
  local ctx = context_mod.from_buffer(opts)
  local lang_adapter, fw_adapter, gen_adapter, err = resolve_adapters(ctx)
  if err or not lang_adapter or not fw_adapter or not gen_adapter then
    vim.notify("specforge: " .. tostring(err), vim.log.levels.WARN)
    return nil
  end

  local fn_info = lang_adapter.get_current_function(ctx)
  if not fn_info then
    vim.notify("specforge: Cursor is not inside a function or handler", vim.log.levels.WARN)
    return nil
  end

  local routes = fw_adapter.discover_routes(ctx.project, lang_adapter)
  local route = discovery.match_route_to_handler(fn_info, routes)

  local ep = inference.build_endpoint({
    fn_info = fn_info,
    route = route,
    project = ctx.project,
    lang_adapter = lang_adapter,
    fw_adapter = fw_adapter,
    gen_adapter = gen_adapter,
    mode = mode,
  })

  local function render(target_ep)
    if mode == "update" and fn_info.existing_doc_lines then
      return gen_adapter.update(target_ep, fn_info.existing_doc_lines, ctx.project.config)
    end
    return gen_adapter.generate(target_ep, ctx.project.config)
  end

  local doc_lines = render(ep)
  local confirm = opts.confirm
  if confirm == nil then
    confirm = ctx.project.config.ui and ctx.project.config.ui.confirm
  end

  if confirm then
    preview_ui.confirm_endpoint({
      endpoint = ep,
      render_fn = render,
      ui_config = ctx.project.config.ui,
      title = mode == "update" and "Specforge Update Preview" or "Specforge Generate Preview",
      on_confirm = function(_, final_lines)
        synchronization.apply_to_buffer(ctx.bufnr, fn_info, final_lines)
        vim.notify("specforge: Documentation applied for " .. fn_info.name, vim.log.levels.INFO)
      end,
    })
    return { endpoint = ep, lines = doc_lines, applied = false }
  end

  synchronization.apply_to_buffer(ctx.bufnr, fn_info, doc_lines)
  return { endpoint = ep, lines = doc_lines, applied = true }
end

---@param opts? table
function M.generate_current(opts)
  return run_doc_flow("generate", opts)
end

---@param opts? table
function M.update_current(opts)
  return run_doc_flow("update", opts)
end

---@param opts? table
---@return SpecforgeDiagnostic[]|nil
function M.validate_current(opts)
  opts = opts or {}
  local ctx = context_mod.from_buffer(opts)
  local lang_adapter, fw_adapter, gen_adapter, err = resolve_adapters(ctx)
  if err or not lang_adapter or not fw_adapter or not gen_adapter then
    vim.notify("specforge: " .. tostring(err), vim.log.levels.WARN)
    return nil
  end

  local fn_info = lang_adapter.get_current_function(ctx)
  if not fn_info then
    vim.notify("specforge: Cursor is not inside a function or handler", vim.log.levels.WARN)
    return nil
  end

  local routes = fw_adapter.discover_routes(ctx.project, lang_adapter)
  local route = discovery.match_route_to_handler(fn_info, routes)
  local ep = inference.build_endpoint({
    fn_info = fn_info,
    route = route,
    project = ctx.project,
    lang_adapter = lang_adapter,
    fw_adapter = fw_adapter,
    gen_adapter = gen_adapter,
    mode = "validate",
  })

  local diags = validation.validate_handler(ep, fn_info, gen_adapter, lang_adapter, ctx.project)
  if opts.publish_diagnostics ~= false then
    validation.publish_diagnostics(ctx.bufnr, diags)
  end

  if opts.silent ~= true then
    if #diags == 0 then
      vim.notify("specforge: Documentation for " .. fn_info.name .. " is valid", vim.log.levels.INFO)
    else
      local lines = { "Validation issues for " .. fn_info.name .. ":", "" }
      for _, d in ipairs(diags) do
        table.insert(lines, string.format("L%d [%s] %s", d.line or 1, d.code, d.message))
      end
      preview_ui.show_text("Specforge Validation", lines, ctx.project.config.ui)
    end
  end

  return diags
end

---@param opts? table
---@return SpecforgeEndpoint[]|nil
function M.discover_project(opts)
  opts = opts or {}
  local ctx = context_mod.from_buffer(opts)
  local lang_adapter, fw_adapter, gen_adapter, err = resolve_adapters(ctx)
  if err or not lang_adapter or not fw_adapter then
    vim.notify("specforge: " .. tostring(err), vim.log.levels.WARN)
    return nil
  end

  local endpoints = discovery.discover_all(ctx.project, lang_adapter, fw_adapter, gen_adapter)
  if opts.silent ~= true then
    local lines = {
      string.format("Discovered %d endpoint(s) in %s", #endpoints, ctx.project.root),
      string.rep("─", 60),
    }
    for _, ep in ipairs(endpoints) do
      local m = endpoint_mod.has_value(ep.method) and ep.method.value or "?"
      local p = endpoint_mod.has_value(ep.path) and ep.path.value or "?"
      local h = ep.id ~= "" and ep.id or ep.metadata.handler
      table.insert(lines, string.format("%-7s %-30s -> %s", m, p, h))
    end
    preview_ui.show_text("Specforge Endpoints", lines, ctx.project.config.ui)
  end

  return endpoints
end

return M
