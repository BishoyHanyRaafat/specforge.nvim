# Adapter Refactor Status

The adapter and common API contract migration supports Go/Gin/Swaggo and Rust/Axum/utoipa. These parsing tasks remain before the broader no-pattern goal is complete:

- Frameworks declare required `current_route` and optional `route_discovery` capabilities. Current-route lookup is callback-based; project discovery checks the optional capability.
- Common services are namespaced under `source`, `ts`, `lsp`, `text`, `project`, and `adapter`.
- Registration validates adapter shape, capabilities, and language/framework compatibility. Adapter authors can use `tests/adapter_contract.lua` with `contracts.validate`.
- Generate, update, and validate guard asynchronous results against invalid or changed buffers and report route/generation failures.
- LSP is optional; Gin falls back to local project scanning, and Axum uses local Tree-sitter scanning.
- Rust and Axum fixture coverage runs through the reusable adapter suite. Rust requires an installed Tree-sitter Rust parser.
- Project configuration is JSON-only through `.specforge.json`.
- Gin route and handler inference still contains Lua pattern matching over Go source text. Migrate it to Tree-sitter call inspection, including multiline registrations and helper calls.
- Swaggo comment parsing still uses Lua patterns. Replace it with the shared token helpers if the no-pattern requirement applies to documentation syntax too.

Run the headless suite with the command in the README. Additional frameworks and unsupported Axum macro forms remain future work.
