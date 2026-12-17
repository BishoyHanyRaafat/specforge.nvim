local project = require("specforge.project")
local go_parser = require("specforge.adapters.languages.go_parser")

local M = {
  name = "go",
}

local PRIMITIVES = {
  string = true,
  bool = true,
  int = true,
  int8 = true,
  int16 = true,
  int32 = true,
  int64 = true,
  uint = true,
  uint8 = true,
  uint16 = true,
  uint32 = true,
  uint64 = true,
  float32 = true,
  float64 = true,
  byte = true,
  rune = true,
  any = true,
  ["interface{}"] = true,
}

---@param filepath string
---@return string[]|nil
local function read_lines(filepath)
  local fh = io.open(filepath, "r")
  if not fh then
    return nil
  end
  local content = fh:read("*a")
  fh:close()
  return vim.split(content, "\n", { plain = true })
end

---@param ctx table
---@return boolean
function M.supports(ctx)
  if ctx.filetype == "go" then
    return true
  end
  if ctx.file and ctx.file:sub(-3) == ".go" then
    return true
  end
  if ctx.project and ctx.project.root then
    if vim.fn.filereadable(ctx.project.root .. "/go.mod") == 1 then
      return true
    end
  end
  return false
end

---Attempt Tree-sitter function detection first; return nil if parser unavailable.
---@param ctx table
---@return SpecforgeFunctionInfo|nil
local function treesitter_current_function(ctx)
  if not ctx.bufnr or not vim.api.nvim_buf_is_valid(ctx.bufnr) then
    return nil
  end
  local ok_parser, parser = pcall(vim.treesitter.get_parser, ctx.bufnr, "go")
  if not ok_parser or not parser then
    return nil
  end
  local trees = parser:parse()
  if not trees or not trees[1] then
    return nil
  end
  local root = trees[1]:root()
  local row = math.max(0, (ctx.cursor and ctx.cursor.line or 1) - 1)
  local col = ctx.cursor and ctx.cursor.col or 0
  local node = root:named_descendant_for_range(row, col, row, col)
  while node do
    local ntype = node:type()
    if ntype == "function_declaration" or ntype == "method_declaration" then
      local srow, _, erow, _ = node:range()
      -- Use parser on the buffer lines and match by start_line for unified metadata
      local fns = go_parser.parse_functions(ctx.lines or {}, ctx.file)
      for _, fn in ipairs(fns) do
        if fn.start_line == (srow + 1) and fn.end_line == (erow + 1) then
          return fn
        end
        if (srow + 1) >= fn.start_line and (srow + 1) <= fn.end_line then
          return fn
        end
      end
      break
    end
    node = node:parent()
  end
  return nil
end

---@param ctx table
---@return SpecforgeFunctionInfo|nil
function M.get_current_function(ctx)
  local ts_fn = treesitter_current_function(ctx)
  if ts_fn then
    return ts_fn
  end

  local lines = ctx.lines
  if (not lines or #lines == 0) and ctx.file and ctx.file ~= "" then
    lines = read_lines(ctx.file)
  end
  if not lines then
    return nil
  end

  local cursor_line = ctx.cursor and ctx.cursor.line or 1
  local functions = go_parser.parse_functions(lines, ctx.file)
  for _, fn in ipairs(functions) do
    local doc_start = fn.existing_doc_start or fn.start_line
    if cursor_line >= doc_start and cursor_line <= fn.end_line then
      return fn
    end
  end
  return nil
end

---@param project_root string
---@param opts? { include_tests?: boolean }
---@return SpecforgeFunctionInfo[]
function M.list_functions(project_root, opts)
  opts = opts or {}
  local files = project.list_files(project_root, ".go")
  local all_fns = {}
  for _, filepath in ipairs(files) do
    if opts.include_tests or not filepath:match("_test%.go$") then
      local lines = read_lines(filepath)
      if lines then
        for _, fn in ipairs(go_parser.parse_functions(lines, filepath)) do
          table.insert(all_fns, fn)
        end
      end
    end
  end
  return all_fns
end

---@param project_root string
---@param type_name string
---@param context_file? string
---@return SpecforgeTypeInfo|nil
function M.get_type_info(project_root, type_name, context_file)
  if not type_name or type_name == "" then
    return nil
  end

  -- Strip pointer, slice, or map prefix when looking up underlying type
  local clean = type_name:gsub("^%*", ""):gsub("^%[%]%*", ""):gsub("^%[%]", "")
  if PRIMITIVES[clean] then
    return {
      name = clean,
      kind = "primitive",
      fields = {},
    }
  end

  if clean:match("^map%[") then
    return {
      name = clean,
      kind = "alias",
      fields = {},
    }
  end

  local pkg_hint, short_name = clean:match("^([%a_][%w_]*)%.([%a_][%w_]*)$")
  local target_name = short_name or clean

  -- 1. Check context_file first if unqualified
  if not pkg_hint and context_file and context_file ~= "" then
    local ctx_lines = read_lines(context_file)
    if ctx_lines then
      for _, t in ipairs(go_parser.parse_types(ctx_lines, context_file)) do
        if t.name == target_name then
          return t
        end
      end
    end
  end

  -- 2. Scan project .go files
  local context_dir = context_file and context_file ~= "" and vim.fs.dirname(context_file) or nil
  local files = project.list_files(project_root, ".go")

  -- Prioritize same directory when unqualified
  if not pkg_hint and context_dir then
    for _, filepath in ipairs(files) do
      if vim.fs.dirname(filepath) == context_dir and not filepath:match("_test%.go$") then
        local lines = read_lines(filepath)
        if lines then
          for _, t in ipairs(go_parser.parse_types(lines, filepath)) do
            if t.name == target_name then
              return t
            end
          end
        end
      end
    end
  end

  for _, filepath in ipairs(files) do
    if not filepath:match("_test%.go$") then
      local lines = read_lines(filepath)
      if lines then
        local types = go_parser.parse_types(lines, filepath)
        for _, t in ipairs(types) do
          if t.name == target_name then
            if not pkg_hint or t.package == pkg_hint then
              return t
            end
          end
        end
      end
    end
  end

  return nil
end

return M
