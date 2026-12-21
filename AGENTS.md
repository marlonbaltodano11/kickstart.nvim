# AGENTS.md

Personal Neovim configuration (kickstart.nvim fork using `vim.pack`).

## Commits

- Prefer focused commits with a module slug naming the primary area changed,
  for example `macros`, `telescope`, `git`, `neotest`, `ui`.
- Do not commit unrelated changes together.

## Tests

Headless specs live in `tests/` and run from the repository root:

```powershell
nvim --headless --clean -l tests/<name>_spec.lua
```
