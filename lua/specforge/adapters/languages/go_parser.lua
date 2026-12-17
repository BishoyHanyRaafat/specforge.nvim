local M = {}

---@param line string
---@return string
local function trim(line)
  return (line:gsub("^%s+", ""):gsub("%s+$", ""))
end

---Strip comments and string literals while keeping line structure for brace/paren counting.
---@param lines string[]
---@return string[]
function M.mask_literals_and_comments(lines)
  local masked = {}
  local in_block_comment = false
  local in_raw_string = false

  for idx, line in ipairs(lines) do
    local out = {}
    local i = 1
    local len = #line
    while i <= len do
      local ch = line:sub(i, i)
      local nxt = i < len and line:sub(i, i + 1) or ""

      if in_block_comment then
        if nxt == "*/" then
          table.insert(out, "  ")
          in_block_comment = false
          i = i + 2
        else
          table.insert(out, " ")
          i = i + 1
        end
      elseif in_raw_string then
        if ch == "`" then
          table.insert(out, "`")
          in_raw_string = false
        else
          table.insert(out, " ")
        end
        i = i + 1
      else
        if nxt == "//" then
          table.insert(out, string.rep(" ", len - i + 1))
          break
        elseif nxt == "/*" then
          table.insert(out, "  ")
          in_block_comment = true
          i = i + 2
        elseif ch == "`" then
          table.insert(out, "`")
          in_raw_string = true
          i = i + 1
        elseif ch == '"' or ch == "'" then
          local quote = ch
          table.insert(out, quote)
          i = i + 1
          while i <= len do
            local c = line:sub(i, i)
            if c == "\\" then
              table.insert(out, "  ")
              i = i + 2
            elseif c == quote then
              table.insert(out, quote)
              i = i + 1
              break
            else
              table.insert(out, " ")
              i = i + 1
            end
          end
        else
          table.insert(out, ch)
          i = i + 1
        end
      end
    end
    masked[idx] = table.concat(out)
  end

  return masked
end

---Split a Go parameter list string into { name, type } entries.
---@param param_str string
---@return { name: string, type: string }[]
function M.parse_param_list(param_str)
  local params = {}
  local trimmed = trim(param_str)
  if trimmed == "" then
    return params
  end

  -- Split by top-level commas (respecting brackets/parens for func(...) / map[...] / [...]).
  local parts = {}
  local depth_paren, depth_bracket = 0, 0
  local start = 1
  for i = 1, #trimmed do
    local ch = trimmed:sub(i, i)
    if ch == "(" then
      depth_paren = depth_paren + 1
    elseif ch == ")" then
      depth_paren = math.max(0, depth_paren - 1)
    elseif ch == "[" then
      depth_bracket = depth_bracket + 1
    elseif ch == "]" then
      depth_bracket = math.max(0, depth_bracket - 1)
    elseif ch == "," and depth_paren == 0 and depth_bracket == 0 then
      table.insert(parts, trim(trimmed:sub(start, i - 1)))
      start = i + 1
    end
  end
  table.insert(parts, trim(trimmed:sub(start)))

  -- Group identifiers sharing a trailing type (e.g. `a, b string`).
  local pending_names = {}
  for _, part in ipairs(parts) do
    local name, typ = part:match("^([%a_][%w_]*)%s+(.+)$")
    if name and typ then
      for _, pending in ipairs(pending_names) do
        table.insert(params, { name = pending, type = trim(typ) })
      end
      pending_names = {}
      table.insert(params, { name = name, type = trim(typ) })
    elseif part:match("^[%a_][%w_]*$") then
      table.insert(pending_names, part)
    else
      -- Unnamed parameter type
      for _, pending in ipairs(pending_names) do
        table.insert(params, { name = "", type = pending })
      end
      pending_names = {}
      table.insert(params, { name = "", type = part })
    end
  end

  for _, pending in ipairs(pending_names) do
    table.insert(params, { name = "", type = pending })
  end

  return params
end

---@param lines string[]
---@return string|nil
function M.parse_package(lines)
  for _, line in ipairs(lines) do
    local pkg = line:match("^%s*package%s+([%a_][%w_]*)")
    if pkg then
      return pkg
    end
  end
  return nil
end

---Parse receiver, function name, params, and return types from a Go func header.
---@param header string
---@return { receiver?: string, name: string, params: table[], returns: string[] }|nil
local function parse_func_header(header)
  local rest = header:match("^%s*func%s+(.+)$")
  if not rest then
    return nil
  end

  local receiver
  if rest:sub(1, 1) == "(" then
    local close_idx = rest:find("%)")
    if not close_idx then
      return nil
    end
    local recv_raw = trim(rest:sub(2, close_idx - 1))
    -- e.g. `h *Handler` or `*Handler`
    local _, recv_type = recv_raw:match("^([%a_][%w_]*)%s+(.+)$")
    local raw_type = recv_type or recv_raw
    receiver = trim(raw_type):gsub("^%*", "")
    rest = trim(rest:sub(close_idx + 1))
  end

  local name, after_name = rest:match("^([%a_][%w_]*)%s*(.*)$")
  if not name then
    return nil
  end

  -- Handle optional generic type parameters `[T any]`
  if after_name:sub(1, 1) == "[" then
    local depth = 0
    local end_gen
    for i = 1, #after_name do
      local ch = after_name:sub(i, i)
      if ch == "[" then
        depth = depth + 1
      elseif ch == "]" then
        depth = depth - 1
        if depth == 0 then
          end_gen = i
          break
        end
      end
    end
    if end_gen then
      after_name = trim(after_name:sub(end_gen + 1))
    end
  end

  if after_name:sub(1, 1) ~= "(" then
    return nil
  end

  local depth = 0
  local params_end
  for i = 1, #after_name do
    local ch = after_name:sub(i, i)
    if ch == "(" then
      depth = depth + 1
    elseif ch == ")" then
      depth = depth - 1
      if depth == 0 then
        params_end = i
        break
      end
    end
  end
  if not params_end then
    return nil
  end

  local param_str = after_name:sub(2, params_end - 1)
  local ret_str = trim(after_name:sub(params_end + 1))
  ret_str = trim(ret_str:gsub("{%s*$", ""))

  local returns = {}
  if ret_str ~= "" then
    if ret_str:sub(1, 1) == "(" and ret_str:sub(-1) == ")" then
      for _, p in ipairs(M.parse_param_list(ret_str:sub(2, -2))) do
        table.insert(returns, p.type)
      end
    else
      table.insert(returns, ret_str)
    end
  end

  return {
    receiver = receiver,
    name = name,
    params = M.parse_param_list(param_str),
    returns = returns,
  }
end

---Extract contiguous `//` doc comments immediately above `start_line`.
---@param lines string[]
---@param start_line integer
---@return integer|nil, integer|nil, string[]|nil
function M.extract_doc_block(lines, start_line)
  local doc_end = start_line - 1
  if doc_end < 1 then
    return nil, nil, nil
  end
  if not lines[doc_end]:match("^%s*//") then
    return nil, nil, nil
  end
  local doc_start = doc_end
  while doc_start > 1 and lines[doc_start - 1]:match("^%s*//") do
    doc_start = doc_start - 1
  end
  local doc_lines = {}
  for i = doc_start, doc_end do
    table.insert(doc_lines, lines[i])
  end
  return doc_start, doc_end, doc_lines
end

---@param lines string[]
---@param filepath? string
---@return SpecforgeFunctionInfo[]
function M.parse_functions(lines, filepath)
  local masked = M.mask_literals_and_comments(lines)
  local pkg = M.parse_package(lines)
  local functions = {}

  local depth = 0
  local i = 1
  local n = #lines

  while i <= n do
    local mline = masked[i]
    if depth == 0 and mline:match("^%s*func%s+") then
      local start_line = i
      local header_parts = {}
      local body_start_line = i
      local found_brace = false

      while i <= n do
        local cur_raw = lines[i]
        local cur_masked = masked[i]
        local brace_pos = cur_masked:find("{", 1, true)
        if brace_pos then
          table.insert(header_parts, cur_raw:sub(1, brace_pos - 1))
          body_start_line = i
          found_brace = true
          break
        else
          table.insert(header_parts, cur_raw)
          i = i + 1
        end
      end

      if found_brace then
        local header = table.concat(header_parts, " ")
        local parsed = parse_func_header(header)

        -- Track braces from body_start_line to matching closing `}`
        local fn_depth = 0
        local end_line = body_start_line
        local started = false
        for j = body_start_line, n do
          local ml = masked[j]
          for k = 1, #ml do
            local ch = ml:sub(k, k)
            if ch == "{" then
              fn_depth = fn_depth + 1
              started = true
            elseif ch == "}" then
              fn_depth = fn_depth - 1
              if started and fn_depth == 0 then
                end_line = j
                break
              end
            end
          end
          if started and fn_depth == 0 then
            end_line = j
            break
          end
          end_line = j
        end

        if parsed then
          local body_lines = {}
          for j = body_start_line, end_line do
            table.insert(body_lines, lines[j])
          end
          local doc_start, doc_end, doc_lines = M.extract_doc_block(lines, start_line)
          table.insert(functions, {
            name = parsed.name,
            receiver = parsed.receiver,
            package = pkg,
            file = filepath or "",
            start_line = start_line,
            end_line = end_line,
            params = parsed.params,
            returns = parsed.returns,
            body_text = table.concat(body_lines, "\n"),
            existing_doc_start = doc_start,
            existing_doc_end = doc_end,
            existing_doc_lines = doc_lines,
          })
        end

        i = end_line + 1
        depth = 0
      else
        i = i + 1
      end
    else
      for k = 1, #mline do
        local ch = mline:sub(k, k)
        if ch == "{" then
          depth = depth + 1
        elseif ch == "}" then
          depth = math.max(0, depth - 1)
        end
      end
      i = i + 1
    end
  end

  return functions
end

---Parse Go struct tag string like `` `json:"name,omitempty" binding:"required"` ``.
---@param tag_str string|nil
---@return table<string, string>
function M.parse_struct_tags(tag_str)
  local tags = {}
  if not tag_str then
    return tags
  end
  for k, v in tag_str:gmatch('([%w_]+):"(.-)"') do
    tags[k] = v
  end
  return tags
end

---@param lines string[]
---@param filepath? string
---@return SpecforgeTypeInfo[]
function M.parse_types(lines, filepath)
  local masked = M.mask_literals_and_comments(lines)
  local pkg = M.parse_package(lines)
  local types = {}

  local i = 1
  local n = #lines
  local in_type_group = false

  while i <= n do
    local raw = lines[i]
    local mline = trim(masked[i])

    if mline:match("^type%s*%(") then
      in_type_group = true
      i = i + 1
    elseif in_type_group and mline:match("^%)") then
      in_type_group = false
      i = i + 1
    else
      local pattern_prefix = in_type_group and "^" or "^type%s+"
      local struct_name = mline:match(pattern_prefix .. "([%a_][%w_]*)%s+struct%s*{")
      if struct_name then
        local def_line = i
        local fields = {}
        local depth = 0
        local started = false
        local j = i
        while j <= n do
          local ml = masked[j]
          for k = 1, #ml do
            local ch = ml:sub(k, k)
            if ch == "{" then
              depth = depth + 1
              started = true
            elseif ch == "}" then
              depth = depth - 1
            end
          end

          if j > i and depth >= 1 then
            local fline = trim(lines[j])
            -- Strip inline // comment outside backticks
            local tag_content = fline:match("`([^`]*)`")
            local without_tag = fline:gsub("`[^`]*`", "")
            without_tag = trim(without_tag:gsub("//.*$", ""))
            if without_tag ~= "" and without_tag ~= "{" and without_tag ~= "}" then
              local fname, ftype = without_tag:match("^([%a_][%w_]*)%s+(.+)$")
              if fname and ftype then
                table.insert(fields, {
                  name = fname,
                  type = trim(ftype),
                  tags = M.parse_struct_tags(tag_content),
                })
              end
            end
          end

          if started and depth == 0 then
            break
          end
          j = j + 1
        end

        table.insert(types, {
          name = struct_name,
          package = pkg,
          kind = "struct",
          fields = fields,
          file = filepath,
          line = def_line,
        })
        i = j + 1
      else
        local alias_name, target = mline:match(pattern_prefix .. "([%a_][%w_]*)%s*=?%s*([%S]+)")
        if alias_name and target and target ~= "struct" and target ~= "interface" then
          table.insert(types, {
            name = alias_name,
            package = pkg,
            kind = "alias",
            fields = {},
            file = filepath,
            line = i,
          })
        end
        i = i + 1
      end
    end
  end

  return types
end

return M
