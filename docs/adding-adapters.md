# Adding an adapter

Specforge uses three adapter layers. Add an adapter in the layer that owns the behavior, register it, then add a fixture-backed spec. The full suite automatically loads `*_spec.lua` files under `tests/adapters/` and `tests/generators/`.

## 1. Choose the adapter layer

| Adapter | Add it under | It owns |
| --- | --- | --- |
| Language | `lua/specforge/adapters/languages/<name>.lua` | Parsing functions and types for one programming language. |
| Framework | `lua/specforge/adapters/frameworks/<name>.lua` | Route discovery and request/response interpretation for one framework. |
| Generator | `lua/specforge/adapters/generators/<name>.lua` | Reading, generating, updating, and validating one documentation format. |

Keep language-neutral source loading, Tree-sitter, LSP, text, and project mechanics in `lua/specforge/adapters/common/`. Put syntax interpretation in the language or framework adapter that understands it.

## 2. Implement the contract

### Language adapter

A language adapter needs:

```lua
{
  name = "my_language",
  supports = function(ctx) ... end,
  get_current_function = function(ctx) ... end,
  list_functions = function(project_root, opts) ... end,
  get_type_info = function(project_root, type_name, context_file) ... end,
}
```

Return `nil` from `get_current_function` or `get_type_info` when no result is available. `list_functions` should return an empty list when it finds no declarations. Return function and type records using the shapes in `SpecforgeFunctionInfo` and `SpecforgeTypeInfo` in `lua/specforge/adapters/contracts.lua`.

Use `require("specforge.adapters.common")` for shared mechanics. `common.ts.parse(source, language)` returns `root, nil` or `nil, error`; `common.source.open_source()` can read a loaded buffer or a file. Reuse `common.adapter.make_parser()` and related helpers when they fit the language.

### Framework adapter

A framework adapter needs `name`, `language`, `supports`, `capabilities`, `get_current_route`, and `analyze_handler`.

```lua
{
  name = "my_framework",
  language = "my_language",
  capabilities = {
    current_route = true,
    route_discovery = false,
  },
  supports = function(ctx, project) ... end,
  get_current_route = function(fn_info, project, common, callback) ... end,
  analyze_handler = function(fn_info, project, language_adapter) ... end,
}
```

`current_route` must be `true`. Call `callback(routes, err)` once from `get_current_route`; `routes` is a list and can be empty. Keep the callback flow even if lookup can finish immediately. Set `route_discovery` to `true` exactly when the adapter implements `discover_routes(project, common, language_adapter)`; otherwise project-wide discovery reports that the capability is unsupported.

Route records use `SpecforgeRouteInfo`. Provide `method`, normalized `path`, `raw_path`, `handler_name`, `handler_expr`, `file`, `line`, and `middlewares`; `receiver_hint` and `group_prefix` are optional. Framework analysis returns `SpecforgeHandlerAnalysis`, including `is_handler`, `parameters`, and `responses`.

### Generator adapter

A generator needs a unique `name`, non-empty `languages` and `frameworks` arrays, plus these methods:

```lua
parse_existing(lines)
generate(endpoint, config)
update(endpoint, existing_lines, config)
validate(endpoint, existing_lines, language_adapter, project)
```

Each declared framework must use a language in the generator’s `languages` list. `parse_existing` returns parsed documentation or `nil`; generation and update return line arrays; validation returns diagnostic records.

## 3. Register the adapter

For an in-repository adapter, add it to `M.ensure_adapters()` in `lua/specforge/init.lua`. Register languages first, then frameworks, then generators. The contract registry checks field and method types, framework capabilities, and generator compatibility during registration.

```lua
contracts.register_language(require("specforge.adapters.languages.my_language"))
contracts.register_framework(require("specforge.adapters.frameworks.my_framework"))
contracts.register_generator(require("specforge.adapters.generators.my_generator"))
```

If the adapter is for an external plugin, register it through `specforge.adapters.contracts` after calling `require("specforge").ensure_adapters()`. Register the language before its frameworks and register frameworks before generators.

## 4. Add fixture-backed tests

Create a fixture directory with valid source and a `.specforge.json` selecting a registered language, framework, and generator. Add a focused spec such as `tests/adapters/my_framework_spec.lua`:

```lua
local T = require("specforge_test_support")
local framework = require("specforge.adapters.frameworks.my_framework")

describe("My framework adapter", function()
  it("meets the framework contract", function()
    T.assert_adapter_contract("framework", framework)
  end)

  it("works against its fixture project", function()
    local result = T.adapter_suite.run({
      project_root = T.root .. "/tests/fixtures/my_framework",
      expected_routes = {
        { method = "GET", path = "/items", handler_name = "list_items" },
      },
      expected_types = { "Item" },
    })

    assert.are.equal(1, result.checked_handlers)
  end)
end)
```

The shared adapter suite checks configured adapter compatibility, route discovery, current-route callbacks, handler analysis, requested type lookups, and generator round-tripping. It is most useful when the fixture has a complete compatible stack. Add focused tests beside it for parser edge cases, inference details, error handling, or capability behavior unique to your adapter.

If adding a language adapter, framework adapter, or generator to the built-in plugin, register it in `init.lua` before relying on the fixture suite. For external adapters, register them in the spec setup before calling `adapter_suite.run()`.

## 5. Run the checks

From the repository root, run the complete headless suite:

```sh
nvim --headless --clean -n -u tests/minimal_init.lua \
  -c "lua run_specforge_tests('tests/specforge_spec.lua')" -c "qa!"
```

The runner discovers new spec files automatically; no central test list needs updating. Run formatting and whitespace checks too:

```sh
stylua --check lua tests
git diff --check
```

Install the Tree-sitter parser required by the language fixture. See [docs/testing.md](testing.md) for the fixture suite and test runner details.
