# specforge.nvim

Specforge helps keep API documentation in sync with your handlers. It finds routes, infers request and response details, lets you review generated documentation, and checks existing docs for stale information.

## Requirements

- Neovim 0.10 or newer.
- [`nui.nvim`](https://github.com/MunifTanjim/nui.nvim), used for previews, field editing, and the endpoint picker.
- The Tree-sitter parser for the language in your project.
- A supported project stack:
  - Go with Gin and Swaggo.
  - Rust with Axum and utoipa.
- Optional: [`telescope.nvim`](https://github.com/nvim-telescope/telescope.nvim). When installed, Specforge uses it for searchable endpoint selection. Without Telescope, the picker uses NUI.

## Installation

With lazy.nvim:

```lua
{
  "your-org/specforge.nvim",
  ft = { "go", "rust" },
  dependencies = {
    "MunifTanjim/nui.nvim",
    -- Optional searchable picker:
    "nvim-telescope/telescope.nvim",
  },
  config = function()
    require("specforge").setup({
      keymaps = { enabled = true },
    })
  end,
}
```

Remove the Telescope dependency if you prefer the built-in NUI picker. Install the Go or Rust Tree-sitter parser through your parser manager. Rust projects also need the `axum` and `utoipa` crates in their Cargo project.

## Configure a project

Create `.specforge.json` in your project root. Choose the adapters that match your project.

Go, Gin, and Swaggo:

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
      { "code": 500, "type": "common.ErrorResponse" }
    ]
  },
  "tags": {
    "Posts": "Post management"
  }
}
```

Rust, Axum, and utoipa:

```json
{
  "language": "rust",
  "framework": "axum",
  "generator": "utoipa"
}
```

User options passed to `setup()` are merged with the project configuration. Project configuration is JSON data and is not executed.

## Use Specforge

Put the cursor inside a handler, then run one of these commands:

| Command | What it does |
| --- | --- |
| `:SpecforgeGenerate` | Infer endpoint details, preview the generated docs, and apply them after confirmation. |
| `:SpecforgeUpdate` | Refresh generated docs while preserving manual prose where supported. |
| `:SpecforgeValidate` | Check docs for stale route details and unresolved types. |
| `:SpecforgeDiscover` | Open a searchable list of project endpoints; select one to jump to its handler. |
| `:SpecforgeConfig` | Show the resolved project configuration. |

To edit inferred values in the preview, press `e`, choose a field, and enter its value. Press `y` or Enter to apply, or `q` to close. In the endpoint picker, use the Telescope search prompt when Telescope is installed; the NUI picker supports `j`/`k`, arrow keys, Enter, and `q`/Escape.

The default keymaps are disabled. Enable them with `keymaps.enabled = true`; the defaults are `<leader>sg` (generate), `<leader>su` (update), `<leader>sv` (validate), and `<leader>sd` (discover). Override these under `keymaps` in `setup()` if needed.

Run `:checkhealth specforge` to check adapter registration, Tree-sitter parsers, project configuration, and optional gopls status.

## Tests

Run the headless suite from the repository root:

```sh
nvim --headless --clean -n -u tests/minimal_init.lua \
  -c "lua run_specforge_tests('tests/specforge_spec.lua')" -c "qa!"
```

Adapter developers can use `tests/adapter_contract.lua` for contract checks and `tests/adapter_suite.lua` to run a fixture-backed check against a project with `.specforge.json`. The suite checks route discovery, current-route lookup, handler analysis, optional type resolution, and generator round-tripping.

## Architecture

Language adapters parse declarations, framework adapters interpret routes and handlers, and generator adapters read and write documentation formats. Shared source, Tree-sitter, LSP, text, and project services live under `lua/specforge/adapters/common/`. See [docs/architecture.md](docs/architecture.md) for adapter contracts and [docs/refactor-outstanding.md](docs/refactor-outstanding.md) for known parser limitations.
