# specforge.nvim

Specforge is a Neovim plugin for generating and maintaining API documentation. It discovers routes, infers request and response details with Tree-sitter, and generates Swagger and OpenAPI documentation. Preview changes before applying them, update existing docs, and validate them for stale details.

## Requirements

- Neovim 0.10 or newer.
- [`nui.nvim`](https://github.com/MunifTanjim/nui.nvim), used for previews, field editing, and the endpoint picker.
- The Tree-sitter parser for the language in your project.
- Supported language, framework, and generator combinations are listed in the [configuration reference](docs/configuration.md#top-level-fields).
- Optional: [`telescope.nvim`](https://github.com/nvim-telescope/telescope.nvim). When installed, Specforge uses it for searchable endpoint selection. Without Telescope, the picker uses NUI.

## Installation

With lazy.nvim:

```lua
{
  "BishoyHanyRaafat/specforge.nvim",
  dependencies = {
    "MunifTanjim/nui.nvim",
    -- Optional searchable picker:
    "nvim-telescope/telescope.nvim",
  },
  ---@type SpecforgeSetupOptions
  config = {
    -- Default keybindings:
    -- <leader>spg - Generate Swagger documentation
    -- <leader>spu - Update Swagger documentation
    -- <leader>spv - Validate Swagger documentation
    -- <leader>spd - Discover API routes
    keymaps = { enabled = true },
  }
}
```

Remove the Telescope dependency if you prefer the built-in NUI picker. Install the Tree-sitter parser required by your project through your parser manager. See the [configuration reference](docs/configuration.md#top-level-fields) for available adapter combinations and project requirements.

## Configure a project

Create `.specforge.json` in your project root and choose the adapters for your stack. The [project configuration reference](docs/configuration.md) documents every supported field, value, default, tag matching, and endpoint override.

Project options override matching values passed to `setup()`. Project configuration is JSON data and is not executed.

## Use Specforge

Put the cursor inside a handler, then run one of these commands:

| Command | What it does |
| --- | --- |
| `:SpecforgeGenerate` | Infer endpoint details, preview the generated docs, and apply them after confirmation. |
| `:SpecforgeUpdate` | Refresh generated docs while preserving manual prose where supported. |
| `:SpecforgeValidate` | Check docs for stale route details and unresolved types. |
| `:SpecforgeDiscover` | Open a searchable list of project endpoints; select one to jump to its handler. |
| `:SpecforgeConfig` | Show the resolved project configuration. |
| `:SpecforgeInit` | Create `.specforge.json` with the detected adapters and JSON Schema URL. |

To edit inferred values in the preview, press `e`, choose a field, and enter its value. Press `y` or Enter to apply, or `q` to close. In the endpoint picker, use the Telescope search prompt when Telescope is installed; the NUI picker supports `j`/`k`, arrow keys, Enter, and `q`/Escape.

The default keymaps are disabled. Enable them with `keymaps.enabled = true`; the defaults are `<leader>spg` (generate), `<leader>spu` (update), `<leader>spv` (validate), and `<leader>spd` (discover). Override these under `keymaps` in `setup()` if needed. When the defaults are active and [which-key.nvim](https://github.com/folke/which-key.nvim) is installed, `<leader>sp` appears as the “Specforge” group. which-key.nvim is optional.

Run `:checkhealth specforge` to check adapter registration, Tree-sitter parsers, and project configuration.

## Tests

Run the headless suite and see the fixture-based adapter checks in [docs/testing.md](docs/testing.md).

For adapter contracts, registration, fixture setup, and how to run new adapter tests, see [docs/adding-adapters.md](docs/adding-adapters.md).
