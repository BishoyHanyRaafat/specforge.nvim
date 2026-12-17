# specforge.nvim — Core Data Model & Adapter Contracts

This document defines the foundational abstractions for `specforge.nvim`:

1. **Normalized `Endpoint` Data Model** (`lua/specforge/core/endpoint.lua`)
2. **Layered Adapter Contracts** (`lua/specforge/adapters/contracts.lua`)

The core engine operates exclusively on these contracts and never hardcodes language, framework, or documentation format specifics.

---

## 1. Provenance & Confidence (`InferredValue<T>`)

Every non-structural field that can be inferred or overridden carries provenance and confidence:

```lua
---@alias SpecforgeSource
---| "user"          # Explicitly entered or confirmed by user
---| "existing_doc"  # Parsed from existing documentation comments
---| "config"        # Project or user configuration defaults/overrides
---| "lsp"           # Resolved via LSP semantic analysis
---| "framework"     # Inferred from framework conventions (routes, middleware, helpers)
---| "ast"           # Extracted from syntax/AST analysis
---| "unknown"       # Not yet resolved

---@class SpecforgeInferredValue
---@field value any|nil
---@field source SpecforgeSource
---@field confidence number  # 0.0 .. 1.0
---@field reason? string
```

### Merge Precedence

When combining two values for the same field:
1. Non-`unknown` values always beat `unknown` (`value == nil`).
2. Source priority breaks ties and overrides lower-priority guesses:
   `user` (6) > `existing_doc` (5) > `config` (4) > `lsp` (3) > `framework` (2) > `ast` (1) > `unknown` (0).
   Exception: when synchronizing (`update`), fresh `framework`/`ast`/`lsp` values for structural route/binding facts (such as HTTP method, route path, and path parameters) take precedence over stale `existing_doc` values.

---

## 2. Normalized `Endpoint` Model

```lua
---@class SpecforgeParameter
---@field name string
---@field location "path"|"query"|"header"|"cookie"|"formData"
---@field type string
---@field required boolean
---@field description? string
---@field default? string
---@field source SpecforgeSource
---@field confidence number

---@class SpecforgeRequestBody
---@field type_name string
---@field content_type string
---@field required boolean
---@field description? string
---@field binding_kind? string  # e.g. "json", "query", "uri", "form"

---@class SpecforgeResponse
---@field status_code integer
---@field type_name? string
---@field kind "object"|"array"|"string"|"empty"
---@field description? string
---@field source SpecforgeSource
---@field confidence number

---@class SpecforgeSecurityRequirement
---@field name string
---@field scopes? string[]
---@field source SpecforgeSource
---@field confidence number

---@class SpecforgeEndpointMetadata
---@field language string
---@field framework string
---@field generator string
---@field handler string
---@field receiver? string
---@field package? string
---@field file string
---@field start_line integer
---@field end_line integer
---@field route_file? string
---@field route_line? integer
---@field middlewares? string[]

---@class SpecforgeEndpoint
---@field id string
---@field name SpecforgeInferredValue       # value: string
---@field method SpecforgeInferredValue     # value: string (uppercase HTTP method)
---@field path SpecforgeInferredValue       # value: string (canonical /posts/{id})
---@field raw_path? string                  # framework route syntax (e.g. /posts/:id)
---@field summary SpecforgeInferredValue    # value: string
---@field description SpecforgeInferredValue # value: string
---@field tags SpecforgeInferredValue       # value: string[]
---@field accept SpecforgeInferredValue     # value: string[]
---@field produce SpecforgeInferredValue    # value: string[]
---@field parameters SpecforgeParameter[]
---@field request_body SpecforgeInferredValue # value: SpecforgeRequestBody|nil
---@field responses SpecforgeResponse[]
---@field security SpecforgeSecurityRequirement[]
---@field existing_doc? table
---@field metadata SpecforgeEndpointMetadata
```

---

## 3. Adapter Contracts

### A. Language Adapter (`LanguageAdapter`)

Responsible for syntax/semantic extraction in a single programming language.

Required members:
- `name: string` (e.g. `"go"`)
- `supports(ctx) -> boolean`: returns true if this adapter handles the buffer/project.
- `get_current_function(ctx) -> FunctionInfo|nil`: finds the enclosing function/method at cursor.
- `list_functions(project_root, opts?) -> FunctionInfo[]`: enumerates functions/methods in the project.
- `get_type_info(project_root, type_name, context_file?) -> TypeInfo|nil`: resolves struct/type definition.

### B. Framework Adapter (`FrameworkAdapter`)

Responsible for framework-specific routing, binding, middleware, and response conventions.

Required members:
- `name: string` (e.g. `"gin"`)
- `language: string` (e.g. `"go"`)
- `supports(ctx, project) -> boolean`: returns true if the project/buffer uses this framework.
- `discover_routes(project, lang_adapter) -> RouteInfo[]`: discovers all route registrations in the project.
- `analyze_handler(fn_info, project, lang_adapter) -> HandlerAnalysis`: extracts parameters, request body, responses, security, and tags from a handler.

### C. Generator Adapter (`GeneratorAdapter`)

Responsible for formatting, parsing, updating, and format-level validating documentation output.

Required members:
- `name: string` (e.g. `"swaggo"`)
- `languages: string[]` (e.g. `{"go"}`)
- `parse_existing(lines) -> ParsedDoc|nil`: parses existing doc comments above a handler.
- `generate(endpoint, config) -> string[]`: renders fresh doc lines from an `Endpoint`.
- `update(endpoint, existing_lines, config) -> string[]`: merges `Endpoint` updates into existing doc lines while preserving manual prose and custom annotations.
- `validate(endpoint, existing_lines, lang_adapter, project) -> Diagnostic[]`: validates doc block against `Endpoint` and source types.
