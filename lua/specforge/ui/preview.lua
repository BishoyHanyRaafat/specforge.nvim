local endpoint_mod = require("specforge.core.endpoint")
local input_ui = require("specforge.ui.input")

local M = {}

---@param field SpecforgeInferredValue|nil
---@return string
local function fmt_inferred(field)
  if not endpoint_mod.has_value(field) then
    return "<missing>"
  end
  local val = type(field.value) == "table" and table.concat(field.value, ", ") or tostring(field.value)
  local pct = math.floor((field.confidence or 0) * 100)
  return string.format("%s  [%s %d%%]", val, field.source, pct)
end

---@param ep SpecforgeEndpoint
---@param doc_lines string[]
---@return string[]
local function build_preview_lines(ep, doc_lines)
  local lines = {
    "Specforge Documentation Preview",
    string.rep("─", 60),
    "Handler:   " .. (ep.id ~= "" and ep.id or ep.metadata.handler),
    "Method:    " .. fmt_inferred(ep.method),
    "Route:     " .. fmt_inferred(ep.path),
    "Summary:   " .. fmt_inferred(ep.summary),
    "Tags:      " .. fmt_inferred(ep.tags),
  }

  if endpoint_mod.has_value(ep.request_body) then
    local rb = ep.request_body.value
    table.insert(lines, string.format("Body:      %s (%s)", rb.type_name, rb.content_type))
  else
    table.insert(lines, "Body:      <none>")
  end

  local missing = endpoint_mod.missing_fields(ep)
  if #missing > 0 then
    table.insert(lines, "")
    table.insert(lines, "NEEDS YOUR INPUT:")
    for _, m in ipairs(missing) do
      table.insert(lines, "  • " .. m.label)
    end
  end

  table.insert(lines, "")
  table.insert(lines, "GENERATED ANNOTATIONS:")
  table.insert(lines, string.rep("─", 60))
  for _, dl in ipairs(doc_lines) do
    table.insert(lines, dl)
  end
  table.insert(lines, string.rep("─", 60))
  table.insert(lines, "[y / <CR>] Apply   [e] Edit field   [q / <Esc>] Cancel")

  return lines
end

---@param title string
---@param lines string[]
---@param ui_cfg? table
---@return integer bufnr, integer winid
local function open_float(title, lines, ui_cfg)
  ui_cfg = ui_cfg or {}
  local max_w = ui_cfg.max_width or 92
  local max_h = ui_cfg.max_height or 30

  local width = 56
  for _, l in ipairs(lines) do
    width = math.max(width, #l + 4)
  end
  width = math.min(width, max_w, vim.o.columns - 4)
  local height = math.min(#lines + 1, max_h, vim.o.lines - 4)

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "markdown"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false

  local row = math.max(0, math.floor((vim.o.lines - height) / 2) - 1)
  local col = math.max(0, math.floor((vim.o.columns - width) / 2))

  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    row = row,
    col = col,
    style = "minimal",
    border = ui_cfg.border or "rounded",
    title = " " .. title .. " ",
    title_pos = "center",
  })

  return buf, win
end

---@param title string
---@param lines string[]
---@param ui_cfg? table
function M.show_text(title, lines, ui_cfg)
  local buf, win = open_float(title, lines, ui_cfg)
  local function close()
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_close(win, true)
    end
  end
  vim.keymap.set("n", "q", close, { buffer = buf, silent = true })
  vim.keymap.set("n", "<Esc>", close, { buffer = buf, silent = true })
end

---@param opts { endpoint: SpecforgeEndpoint, render_fn: fun(ep: SpecforgeEndpoint): string[], on_confirm: fun(ep: SpecforgeEndpoint, doc_lines: string[]), ui_config?: table, title?: string }
function M.confirm_endpoint(opts)
  local ep = opts.endpoint
  local doc_lines = opts.render_fn(ep)
  local lines = build_preview_lines(ep, doc_lines)
  local buf, win = open_float(opts.title or "Specforge Preview", lines, opts.ui_config)

  local function close()
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_close(win, true)
    end
  end

  local function refresh()
    doc_lines = opts.render_fn(ep)
    local updated = build_preview_lines(ep, doc_lines)
    if vim.api.nvim_buf_is_valid(buf) then
      vim.bo[buf].modifiable = true
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, updated)
      vim.bo[buf].modifiable = false
    end
  end

  local function accept()
    close()
    opts.on_confirm(ep, doc_lines)
  end

  local function edit()
    input_ui.edit_field(ep, function(changed)
      if changed then
        refresh()
      end
    end)
  end

  vim.keymap.set("n", "y", accept, { buffer = buf, silent = true })
  vim.keymap.set("n", "<CR>", accept, { buffer = buf, silent = true })
  vim.keymap.set("n", "e", edit, { buffer = buf, silent = true })
  vim.keymap.set("n", "q", close, { buffer = buf, silent = true })
  vim.keymap.set("n", "<Esc>", close, { buffer = buf, silent = true })
end

return M
