local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":h:h")
vim.opt.runtimepath:prepend(root)

local T = {
  passed = 0,
  failed = 0,
  suite_stack = {},
}

local function fmt_val(v)
  if type(v) == "table" then
    return vim.inspect(v)
  end
  return tostring(v)
end

local function deep_eq(a, b)
  return vim.deep_equal(a, b)
end

_G.assert = setmetatable({
  is_true = function(val, msg)
    if val ~= true then
      error(msg or ("Expected true, got " .. fmt_val(val)), 2)
    end
  end,
  is_false = function(val, msg)
    if val ~= false then
      error(msg or ("Expected false, got " .. fmt_val(val)), 2)
    end
  end,
  is_nil = function(val, msg)
    if val ~= nil then
      error(msg or ("Expected nil, got " .. fmt_val(val)), 2)
    end
  end,
  is_not_nil = function(val, msg)
    if val == nil then
      error(msg or "Expected non-nil value", 2)
    end
  end,
  are = {
    equal = function(expected, actual, msg)
      if expected ~= actual then
        error(msg or ("Expected " .. fmt_val(expected) .. ", got " .. fmt_val(actual)), 2)
      end
    end,
    same = function(expected, actual, msg)
      if not deep_eq(expected, actual) then
        error(msg or ("Expected same:\n" .. fmt_val(expected) .. "\ngot:\n" .. fmt_val(actual)), 2)
      end
    end,
  },
  has_error = function(fn, msg)
    local ok = pcall(fn)
    if ok then
      error(msg or "Expected function to throw an error", 2)
    end
  end,
}, {
  __call = function(_, cond, msg)
    if not cond then
      error(msg or "Assertion failed", 2)
    end
  end,
})

function _G.describe(name, fn)
  table.insert(T.suite_stack, name)
  fn()
  table.remove(T.suite_stack)
end

function _G.it(name, fn)
  local full = table.concat(T.suite_stack, " > ") .. " > " .. name
  local ok, err = xpcall(fn, debug.traceback)
  if ok then
    T.passed = T.passed + 1
    print("  [PASS] " .. full)
  else
    T.failed = T.failed + 1
    print("  [FAIL] " .. full .. "\n" .. tostring(err))
  end
end

function _G.run_specforge_tests(spec_path)
  dofile(spec_path)
  print(string.format("\nSummary: %d passed, %d failed", T.passed, T.failed))
  if T.failed > 0 then
    vim.cmd("cq 1")
  end
end
