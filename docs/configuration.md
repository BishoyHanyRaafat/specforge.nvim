# Project configuration

Specforge reads project settings from a JSON file named `.specforge.json` at the project root. It never executes project configuration. JSON syntax errors are reported by `:SpecforgeConfig` and `:checkhealth specforge`.

Project settings are merged over the options passed to `require("specforge").setup()`. Per-endpoint settings in `endpoints` override inferred values for the selected endpoint. Keymaps are configured through `setup()`; project JSON does not register keymaps.

## Editor completion and validation

Add the schema URL as the `$schema` property in `.specforge.json` to enable editor completion and validation:

```json
{
  "$schema": "https://raw.githubusercontent.com/BishoyHanyRaafat/specforge.nvim/main/schemas/specforge.schema.json",
  "language": "go",
  "framework": "gin",
  "generator": "swaggo"
}
```

The schema is maintained at [`schemas/specforge.schema.json`](../schemas/specforge.schema.json).
JSON does not support comments, so the schema provides field descriptions, defaults, and examples through editor completion and hover help instead.

Run `:SpecforgeInit` from a supported project to create a minimal configuration with the detected language, framework, generator, and schema URL. The command leaves an existing `.specforge.json` untouched and reports an error if it cannot detect a compatible adapter set.

## Complete example

```json
{
  "language": "go",
  "framework": "gin",
  "generator": "swaggo",
  "defaults": {
    "accept": "json",
    "produce": ["json"],
    "security": [
      "BearerAuth",
      { "name": "ApiKeyAuth", "scopes": [] }
    ],
    "errors": [
      { "code": 400, "type": "common.ErrorResponse", "description": "Invalid request" },
      { "code": 500, "type": "common.ErrorResponse" }
    ],
    "middleware_security": {
      "Auth": "BearerAuth",
      "ApiKey": "ApiKeyAuth"
    }
  },
  "tags": {
    "Users": "User management",
    "Posts": "Post management"
  },
  "endpoints": {
    "POST /api/v1/posts": {
      "summary": "Create a post",
      "description": "Creates a post for the current user.",
      "tags": ["Posts"],
      "responses": [
        { "code": 201, "type": "PostResponse", "kind": "object", "description": "Created" }
      ]
    }
  },
  "ui": {
    "confirm": true,
    "border": "rounded",
    "max_width": 92,
    "max_height": 30
  }
}
```

For Rust, use the compatible adapter names:

```json
{
  "language": "rust",
  "framework": "axum",
  "generator": "utoipa"
}
```

## Top-level fields

| Field | Type | Meaning |
| --- | --- | --- |
| `language` | string | Language adapter. Supported values: `go`, `rust`. |
| `framework` | string | Framework adapter. Supported values: `gin`, `axum`. Gin requires `go`; Axum requires `rust`. |
| `generator` | string | Documentation adapter. Supported values: `swaggo`, `utoipa`. Swaggo supports Gin/Go; utoipa supports Axum/Rust. |
| `defaults` | object | Project-wide fallback response, content-type, and security settings. |
| `tags` | object of string to string | Canonical tag names used when route segments are inferred. See [Tag map](#tag-map). |
| `endpoints` | object | Overrides keyed by endpoint ID or by `METHOD /path`. |
| `ui` | object | Preview and popup options. |

The adapter names are exact and case-sensitive. A generator must match both the configured language and framework.

## Tag map

The keys in `tags` are tag names. Specforge compares them case-insensitively with route group or path segments and uses the configured key’s spelling when they match. For example, a route in a `/posts` group can use the canonical tag `Posts`:

```json
{
  "tags": {
    "Posts": "Post management",
    "Users": "User management"
  }
}
```

The map does **not** apply every listed tag to every endpoint. A matching route receives one inferred tag. Values must be strings, but their text is not currently emitted into generated documentation; they can serve as notes for people maintaining the config. If a route segment does not match a key, Specforge derives a tag from the route segment. If no usable route segment is available, it may derive one from the handler receiver.

Use `endpoints` when you want to set or replace tags for a particular endpoint.

## `defaults` fields

| Field | Accepted value | Behavior |
| --- | --- | --- |
| `accept` | media type string or array of strings | Fallback request media types, used when the handler does not provide an inferred value. Example: `"json"` or `["json", "xml"]`. |
| `produce` | media type string or array of strings | Fallback response media types. |
| `security` | array of strings or objects | Project-wide security requirements, used when route middleware did not infer any. A string is a scheme name; an object has `name` and optional `scopes` string array. |
| `errors` | array of objects | Responses added to every endpoint. Each object needs numeric `code`; optional fields are `type`, `kind`, and `description`. |
| `middleware_security` | object of string to string | Maps a literal, case-insensitive substring of a detected middleware name to a security scheme name. Defaults include common Gin auth middleware names mapped to `BearerAuth` and `ApiKeyAuth`. |

Supported response `kind` values are `object`, `array`, `string`, and `empty`. The `type` field is a Go or Rust type understood by the selected language adapter; omit it for an empty response. For generator-specific syntax, see the configured generator’s documentation.

`middleware_security` applies when the framework adapter reports middleware names.

## `endpoints` overrides

Each key is either an endpoint ID (for example, `PostHandler.CreatePost`) or the exact uppercase method and normalized route path (for example, `POST /api/v1/posts`). Method/path keys are useful when the endpoint ID is not convenient or stable.

Supported override fields:

- `summary`: string.
- `description`: string.
- `tags`: array of tag-name strings.
- `responses`: array using the response fields described above.

Example:

```json
{
  "endpoints": {
    "GET /users/{id}": {
      "summary": "Get a user",
      "tags": ["Users"],
      "responses": [
        { "code": 200, "type": "User", "kind": "object" },
        { "code": 404, "type": "ErrorResponse", "kind": "object" }
      ]
    }
  }
}
```

## `ui` fields

| Field | Type | Default | Meaning |
| --- | --- | --- | --- |
| `confirm` | boolean | `true` | Show the generated documentation preview before applying it. |
| `border` | NUI-supported border style string | `rounded` | Border style for Specforge popups and menus. |
| `max_width` | number | `92` | Maximum preview width in cells. |
| `max_height` | number | `30` | Maximum preview height in rows. |

## User options outside project JSON

`require("specforge").setup()` can also set `keymaps`:

```lua
require("specforge").setup({
  keymaps = {
    enabled = true,
    generate = "<leader>spg",
    update = "<leader>spu",
    validate = "<leader>spv",
    discover = "<leader>spd",
  },
})
```

Keymap values are normal-mode mapping strings. `enabled` must be `true` to register them. The project JSON file does not register mappings.
When the default mappings are enabled and which-key.nvim is installed, Specforge adds the `<leader>sp` group. Custom keymaps do not add this group; which-key.nvim remains optional.
