# Specforge Architecture

Specforge separates plugin orchestration from language, framework, and documentation-format behavior. Supported stacks are Go, Gin, and Swaggo, and Rust, Axum, and utoipa.

## Adapter contracts

### Language adapters

A language adapter declares `name`, `supports(ctx)`, `get_current_function(ctx)`, `list_functions(project_root, opts?)`, and `get_type_info(project_root, type_name, context_file?)`. It owns language syntax interpretation and uses the shared Tree-sitter and source services for mechanics.

### Framework adapters

A framework adapter declares `name`, `language`, `supports(ctx, project)`, `capabilities`, `get_current_route(fn_info, project, common, callback)`, and `analyze_handler(fn_info, project, lang_adapter)`.

`capabilities.current_route` is required and true. `get_current_route` calls back with zero or more route records and an optional error. `capabilities.route_discovery` is a boolean and must agree with the presence of `discover_routes(project, common, lang_adapter)`. Project discovery returns an unsupported-capability error when that capability is absent.

Gin uses LSP references for current-route lookup when gopls is available. It falls back to local Tree-sitter-backed project scanning when LSP is unavailable. Axum uses local Tree-sitter route scanning. Both return the same route record shape.

### Generator adapters

A generator declares `name`, non-empty `languages` and `frameworks` arrays, and `parse_existing`, `generate`, `update`, and `validate` methods. Every declared framework must use a language in the generator's language list.

`contracts.validate(kind, adapter)` checks adapter declarations before registration. `tests/adapter_contract.lua` is a reusable assertion helper for adapter authors.

## Common services

`require("specforge.adapters.common")` exposes:

- `source`: loaded-buffer and file-backed source access.
- `ts`: Tree-sitter parse and node helpers. Parse returns `root, nil` or `nil, error`.
- `lsp`: optional requests with callback errors for unavailable clients and failed requests.
- `text`: literal token and argument-list helpers.
- `project`: generic file traversal and project type resolution.
- `adapter`: shared language-adapter mechanics without language-specific interpretation.

The common layer handles source access, Tree-sitter traversal primitives, project file collection, type lookup, and text tokens. Go and Rust adapters interpret language declarations; Gin and Axum adapters interpret framework routes and handlers.

Rust projects need an installed Tree-sitter Rust parser. The Axum adapter recognizes router `.route()` registrations, chained method handlers, and nested `.nest()` routers. The utoipa generator writes `#[utoipa::path]` attributes.

## Engine flow

Generate, update, and validate ask the framework for current routes through its callback. Adapter lookup, inference, rendering, and buffer application failures are surfaced to the user. Operations check that the target buffer still exists and has not changed before consuming an asynchronous result or applying edits.

Project discovery is separate and uses the optional `route_discovery` capability. It does not require an LSP client.

## Configuration

Project configuration is JSON-only and loaded from `.specforge.json`. User configuration is supplied to `require("specforge").setup(opts)`. Project files are data and are never executed.
