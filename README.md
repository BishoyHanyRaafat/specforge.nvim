# specforge.nvim

Framework-aware API documentation assistant for Neovim. `specforge.nvim` analyzes your source code, discovers route registrations and request/response types, merges project-level conventions, previews inferred metadata, and keeps documentation synchronized as your handlers evolve.

**Initial stack:** Go + Gin + Swaggo.

## Architecture

`specforge.nvim` separates responsibilities into three independent adapter layers orchestrated by a normalized core engine:

- **Core Engine** (`lua/specforge/core/`):
  - `endpoint.lua`: Normalized `Endpoint` model with `InferredValue<T>` provenance (`user`, `existing_doc`, `config`, `lsp`, `framework`, `ast`, `unknown`) and confidence scores.
  - `discovery.lua`: Matches discovered routes to handler declarations.
  - `inference.lua`: Merges AST/framework facts, project defaults, per-endpoint overrides, and existing documentation.
  - `validation.lua` & `synchronization.lua`: Validates docs against source code/types and updates buffers without clobbering manual prose.
- **Adapters** (`lua/specforge/adapters/`):
  - `contracts.lua`: Runtime-checked contracts for Language, Framework, and Generator adapters.
  - `languages/go.lua`: Tree-sitter-based Go function and type extraction.
  - `frameworks/gin.lua`: Gin route discovery (nested `Group`, `Use`, `Handle`, helper registration calls) and handler analysis (`ShouldBindJSON`, `ShouldBindQuery`, `ShouldBindUri`, `c.Param`, `c.Query`, `c.JSON`, `c.Status`, configured `response_helpers`).
  - `generators/swaggo.lua`: Thin adapter entry point for focused Swaggo parsing, rendering, and validation modules.

See [docs/architecture.md](docs/architecture.md) for the complete data model and adapter contracts.

## Installation (lazy.nvim)

```lua
{
  "your-org/specforge.nvim",
  ft = { "go" },
  config = function()
    require("specforge").setup({
      keymaps = {
        enabled = true,
      },
    })
  end,
}
```

## Commands

| Command             | Description                                                    |
| ------------------- | -------------------------------------------------------------- |
| `:SpecforgeGenerate` | Infer metadata, preview, and insert docs for current handler   |
| `:SpecforgeUpdate`   | Sync existing docs with code changes without losing manual text |
| `:SpecforgeValidate` | Check current handler docs for stale routes or invalid types   |
| `:SpecforgeDiscover` | Discover and list all endpoints in the project                 |
| `:SpecforgeConfig`   | Inspect resolved configuration and project root                |

Run `:checkhealth specforge` to inspect Neovim compatibility, adapter contracts, Tree-sitter availability, project JSON configuration, and optional gopls status.


## Project Configuration (`.specforge.json`)

Place a non-executable `.specforge.json` file in your project root:

```json
{
  "language": "go",
  "framework": "gin",
  "generator": "swaggo",
  "defaults": {
    "accept": "json",
    "produce": "json",
    "errors": [
      { "code": 400, "type": "common.ErrorResponse" },
      { "code": 401, "type": "common.ErrorResponse" },
      { "code": 500, "type": "common.ErrorResponse" }
    ],
    "response_helpers": {
      "common.BadRequest": { "code": 400, "type": "common.ErrorResponse" }
    }
  },
  "tags": {
    "Posts": "Post management",
    "Users": "User management"
  }
}
```

## Running Tests

```sh
nvim --headless --clean -n -u tests/minimal_init.lua -c "lua run_specforge_tests('tests/specforge_spec.lua')" -c "qa!"
```

## Testing an Adapter Fixture

Adapter authors can use `tests/adapter_contract.lua` to check a single declaration and `tests/adapter_suite.lua` for a fixture-backed integration check. The fixture root must contain `.specforge.json` selecting registered adapters.

```lua
local adapter_suite = dofile("tests/adapter_suite.lua")

local result = adapter_suite.run({
  project_root = "tests/fixtures/my_api",
  expected_routes = {
    { method = "GET", path = "/health", handler_name = "Health" },
  },
  expected_types = { "HealthResponse" },
})

assert(result.checked_handlers == 1)
```

The suite checks adapter compatibility, route discovery, current-route callbacks, handler analysis, type lookup when requested, and generator round-tripping. It waits for asynchronous route lookup up to `timeout_ms` (5 seconds by default) and closes buffers it opened.
