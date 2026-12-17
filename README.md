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
  - `languages/go.lua` (+ `go_parser.lua`): Tree-sitter + pure-Lua Go AST/type parser fallback.
  - `frameworks/gin.lua`: Gin route discovery (nested `Group`, `Use`, `Handle`, helper registration calls) and handler analysis (`ShouldBindJSON`, `ShouldBindQuery`, `ShouldBindUri`, `c.Param`, `c.Query`, `c.JSON`, `c.Status`, configured `response_helpers`).
  - `generators/swaggo.lua`: Generates, parses, updates, and validates Swaggo godoc comments.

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

## Project Configuration (`.specforge.lua` or `.specforge.json`)

Place `.specforge.lua` (trusted via Neovim `:trust`) or `.specforge.json` in your project root:

```lua
return {
  language = "go",
  framework = "gin",
  generator = "swaggo",

  defaults = {
    accept = "json",
    produce = "json",
    errors = {
      { code = 400, type = "common.ErrorResponse" },
      { code = 401, type = "common.ErrorResponse" },
      { code = 500, type = "common.ErrorResponse" },
    },
    response_helpers = {
      ["common.BadRequest"] = { code = 400, type = "common.ErrorResponse" },
    },
  },

  tags = {
    Posts = "Post management",
    Users = "User management",
  },
}
```

## Running Tests

```sh
nvim --headless --clean -n -u tests/minimal_init.lua -c "lua run_specforge_tests('tests/specforge_spec.lua')" -c "qa!"
```
