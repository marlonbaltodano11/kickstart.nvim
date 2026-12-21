--- `:checkhealth kickstart`: external tools this config expects.

---@param exe string
---@param purpose string
---@param required boolean|nil
local function check_executable(exe, purpose, required)
  local path = vim.fn.exepath(exe)
  if path ~= '' then
    vim.health.ok(string.format('%s: %s', exe, path))
  elseif required then
    vim.health.error(string.format('%s not found (%s)', exe, purpose))
  else
    vim.health.warn(string.format('%s not found (%s)', exe, purpose))
  end
end

---@param name string
---@param purpose string
local function check_env(name, purpose)
  if vim.env[name] and vim.env[name] ~= '' then
    vim.health.ok(string.format('%s is set (%s)', name, purpose))
  else
    vim.health.warn(string.format('%s is not set (%s)', name, purpose))
  end
end

local function check_version()
  local verstr = tostring(vim.version())
  if vim.version.ge(vim.version(), '0.12') then
    vim.health.ok(string.format("Neovim version is: '%s'", verstr))
  else
    vim.health.error(string.format("Neovim '%s' is too old: vim.pack needs 0.12+", verstr))
  end
end

return {
  check = function()
    vim.health.start 'kickstart: core'
    check_version()
    check_executable('git', 'vim.pack, gitsigns, fugitive', true)
    check_executable('rg', 'Telescope live grep', true)
    check_executable('make', 'telescope-fzf-native build; without it the fzf sorter is skipped')

    vim.health.start 'kickstart: .NET'
    check_executable('dotnet', 'Roslyn (easy-dotnet), neotest-dotnet', true)
    check_executable('netcoredbg', 'DAP for C# and test debugging')

    vim.health.start 'kickstart: Lua'
    check_executable('lua-language-server', 'lua_ls')
    check_executable('stylua', 'Lua formatting (conform)')

    vim.health.start 'kickstart: Python'
    check_executable('basedpyright', 'Python LSP')
    check_executable('ruff', 'Python linter/formatter/LSP')

    vim.health.start 'kickstart: AI'
    check_executable('opencode', 'CodeCompanion chat (ACP) and :CodeCompanionCLI')
    check_env('DEEPSEEK_API_KEY', 'minuet ghost text and the DeepSeek adapter')
    check_env('OPENROUTER_API_KEY', 'CodeCompanion inline and history titles')

    vim.health.start 'kickstart: Markdown'
    check_executable('markdownlint-cli2', 'lint + `<leader>f` fixes (Mason)')
    check_executable('prettier', 'formatting for md/json/yaml/ts (Mason)')

    if vim.fn.has 'win32' == 1 then
      vim.health.start 'kickstart: Windows'
      if vim.g.pwsh_path and vim.fn.executable(vim.g.pwsh_path) == 1 then
        vim.health.ok('PowerShell: ' .. vim.g.pwsh_path .. ' (<leader>`)')
      else
        vim.health.warn('PowerShell not found at ' .. tostring(vim.g.pwsh_path) .. ' (<leader>`)')
      end
      if vim.g.git_bash_path and vim.fn.executable(vim.g.git_bash_path) == 1 then
        vim.health.ok('Git Bash: ' .. vim.g.git_bash_path .. ' (:Bash)')
      else
        vim.health.warn('Git Bash not found at ' .. tostring(vim.g.git_bash_path) .. ' (:Bash)')
      end
    end
  end,
}
