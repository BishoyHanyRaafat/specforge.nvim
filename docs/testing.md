# Testing Specforge

Run the plugin test suite from the repository root:

```sh
nvim --headless --clean -n -u tests/minimal_init.lua \
  -c "lua run_specforge_tests('tests/specforge_spec.lua')" -c "qa!"
```

The suite uses the lightweight test runner in `tests/minimal_init.lua`. It covers core endpoint behavior, config resolution, common adapter helpers, adapter contracts, the Go/Gin/Swaggo and Rust/Axum/utoipa fixtures, and engine buffer safety. Install the Go Tree-sitter parser and, for Rust cases, the Rust parser so the fixture tests can parse source files. `nui.nvim` is needed by the UI code; Telescope is optional.

The test entry point `tests/specforge_spec.lua` loads every `*_spec.lua` file under `tests/specs/`, `tests/adapters/`, and `tests/generators/` in sorted order. Tests share adapter and fixture helpers from `tests/test_support.lua`. For implementation and registration steps, see [Adding an adapter](adding-adapters.md).

## Adapter author checks

Use `tests/adapter_contract.lua` to validate one adapter declaration. Use `tests/adapter_suite.lua` to run contract and integration checks against a fixture project. The fixture root must contain `.specforge.json` that selects registered language, framework, and generator adapters.

Example:

```lua
local adapter_suite = dofile("tests/adapter_suite.lua")

local result = adapter_suite.run({
  project_root = "tests/fixtures/my_api",
  expected_types = { "User" },
  expected_routes = {
    { method = "GET", path = "/users", handler_name = "list_users" },
  },
})

assert(result.checked_handlers == 1)
```

The suite checks configuration compatibility, expected project routes, current-route callback results, handler analysis, type lookup when requested, and generator round-tripping. It waits for asynchronous current-route callbacks for up to five seconds by default and cleans up buffers opened during the run.

When adding an adapter, add `tests/adapters/<name>_spec.lua` and a small fixture with representative source and `.specforge.json`. The runner discovers the test file automatically. Start with `adapter_suite.run()` for route, callback, handler, and generator checks, then add focused tests for the adapter’s syntax and inference behavior. Keep fixtures representative of valid source code and avoid asserting unsupported forms as supported behavior.

## Static checks

Run formatting and whitespace checks before committing:

```sh
stylua --check lua tests
git diff --check
```

LuaLS should use Neovim’s LuaJIT runtime and Neovim runtime definitions when checking the plugin. This prevents false warnings for Neovim globals and APIs while checking plugin and test source.
