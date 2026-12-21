# nvim

Personal Neovim configuration for .NET (C#) work on Windows, derived from
[kickstart.nvim](https://github.com/nvim-lua/kickstart.nvim) and kept close to
it so upstream changes can still be merged.

Requires Neovim **0.12+** (plugins are managed with the built-in `vim.pack`;
`nvim-pack-lock.json` is the lockfile).

## Branches

- `master`: personal machines (kickstart-style auto-installs allowed).
- `feat/port-work-config`: port of the work configuration improvements into the
  personal setup (OpenCode + DeepSeek kept, work-only limitations removed).

## Layout

| Path | Purpose |
| :--- | :--- |
| `init.lua` | Kickstart core: options, Telescope, LSP, conform, blink.cmp, Treesitter |
| `lua/config/` | Personal options, keymaps, user commands, `gx` opener |
| `lua/custom/plugins/` | One file per plugin; every top-level file is loaded automatically |
| `lua/custom/plugins/codecompanion/` | CodeCompanion adapters, prompts, skills, keymaps |
| `lua/custom/roslyn-workspace.lua` | Per-repository Roslyn `root_dir` + git watcher that restarts Roslyn after pull/checkout |
| `lua/custom/neotest-dotnet-mtp.lua` | neotest-dotnet patches for Microsoft.Testing.Platform, NUnit names and DAP debugging |
| `lua/custom/macrobank.lua` | Glue around macrobank.nvim (macro bank and live editor) |
| `lua/custom/dotnet-paths.lua` | Path/workspace helpers shared by the .NET modules |
| `lua/kickstart/` | Kickstart optional plugins and `:checkhealth kickstart` |
| `markdownlint/` | Fallback markdownlint-cli2 config (relaxed prose rules) |
| `tests/` | Headless specs (`nvim --headless --clean -l tests/macrobank_spec.lua`) |

## Setup

1. Clone into `%LOCALAPPDATA%\nvim` and start `nvim`; `vim.pack` installs the
   plugins pinned in `nvim-pack-lock.json`.
2. Run `:checkhealth kickstart` and install whatever it reports as missing.
3. `DEEPSEEK_API_KEY` enables minuet ghost text and the DeepSeek adapter;
   `OPENROUTER_API_KEY` enables CodeCompanion inline and history titles; the
   OpenCode CLI (`opencode`) provides the CodeCompanion chat via ACP and
   `:CodeCompanionCLI`.

Update plugins with `:lua vim.pack.update()` (`:write` applies, `:quit`
cancels).

## Formatting

`<leader>f` formats the buffer with conform. Lua uses the project's Stylua
config (falling back to `.stylua.toml`); Markdown runs Prettier followed by
`markdownlint-cli2 --fix`.
