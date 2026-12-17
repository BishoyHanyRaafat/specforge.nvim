local project = require("specforge.project")

local M = {}

---@class SpecforgeContext
---@field bufnr integer
---@field file string
---@field filetype string
---@field cursor { line: integer, col: integer }
---@field lines string[]
---@field project SpecforgeProject

---@param opts? { bufnr?: integer, line?: integer, col?: integer, trust_project_config?: boolean }
---@return SpecforgeContext
function M.from_buffer(opts)
  opts = opts or {}
  local bufnr = opts.bufnr or vim.api.nvim_get_current_buf()
  local file = vim.api.nvim_buf_get_name(bufnr)
  local filetype = vim.bo[bufnr].filetype
  local win_cursor = { 1, 0 }
  if bufnr == vim.api.nvim_get_current_buf() then
    local ok, pos = pcall(vim.api.nvim_win_get_cursor, 0)
    if ok and pos then
      win_cursor = pos
    end
  end

  local line = opts.line or win_cursor[1]
  local col = opts.col or win_cursor[2]
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local proj = project.detect(file ~= "" and file or nil, {
    trust_project_config = opts.trust_project_config,
  })

  return {
    bufnr = bufnr,
    file = file,
    filetype = filetype,
    cursor = { line = line, col = col },
    lines = lines,
    project = proj,
  }
end

return M
