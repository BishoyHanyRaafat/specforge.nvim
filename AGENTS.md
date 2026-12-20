# Repository guidance

- Keep language syntax in language adapters and framework syntax in framework adapters. Put language-neutral source, Tree-sitter, LSP, text, and project mechanics under `lua/specforge/adapters/common/`.
- Preserve adapter contracts and document new public helpers with argument and return behavior.
- Add focused fixture-backed tests for behavior changes. Run the headless suite documented in `docs/testing.md` and check Lua formatting with `stylua --check lua tests`.
- Keep user setup and project `.specforge.json` options documented in the README or `docs/configuration.md`.
- Do not commit generated logs or local editor state.
