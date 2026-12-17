local M = {}

local NS = vim.api.nvim_create_namespace("specforge")

---@class SpecforgeDiagnostic
---@field line integer  # 1-indexed line in buffer
---@field severity integer # vim.diagnostic.severity.*
---@field code string
---@field message string

---@param bufnr integer
---@param diagnostics SpecforgeDiagnostic[]
function M.publish_diagnostics(bufnr, diagnostics)
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  local items = {}
  for _, d in ipairs(diagnostics) do
    table.insert(items, {
      lnum = math.max(0, (d.line or 1) - 1),
      col = 0,
      severity = d.severity or vim.diagnostic.severity.WARN,
      source = "specforge",
      code = d.code,
      message = d.message,
    })
  end
  vim.diagnostic.set(NS, bufnr, items, {})
end

---@param bufnr integer
function M.clear_diagnostics(bufnr)
  if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
    vim.diagnostic.reset(NS, bufnr)
  end
end

---@param endpoint SpecforgeEndpoint
---@param fn_info SpecforgeFunctionInfo
---@param gen_adapter SpecforgeGeneratorAdapter
---@param lang_adapter SpecforgeLanguageAdapter
---@param proj SpecforgeProject
---@return SpecforgeDiagnostic[]
function M.validate_handler(endpoint, fn_info, gen_adapter, lang_adapter, proj)
  local existing_lines = fn_info.existing_doc_lines or {}
  if #existing_lines == 0 then
    return {
      {
        line = fn_info.start_line,
        severity = vim.diagnostic.severity.INFO,
        code = "MISSING_DOC",
        message = string.format("Handler '%s' has no %s documentation", fn_info.name, gen_adapter.name),
      },
    }
  end

  local diags = gen_adapter.validate(endpoint, existing_lines, lang_adapter, proj)
  for _, d in ipairs(diags) do
    if not d.line or d.line < 1 then
      d.line = fn_info.existing_doc_start or fn_info.start_line
    elseif fn_info.existing_doc_start and d.relative_line then
      d.line = fn_info.existing_doc_start + d.relative_line - 1
    end
  end
  return diags
end

return M
