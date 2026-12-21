--- markdownlint-cli2 config resolution shared by nvim-lint and conform.
---
--- nvim-lint feeds the buffer through stdin, where markdownlint-cli2 only looks
--- for config files in the cwd, so the config is always passed with `--config`:
--- the project's own file when there is one, otherwise the relaxed default.
local M = {}

local PROJECT_CONFIGS = {
  '.markdownlint-cli2.jsonc',
  '.markdownlint-cli2.yaml',
  '.markdownlint-cli2.cjs',
  '.markdownlint-cli2.mjs',
  '.markdownlint.jsonc',
  '.markdownlint.json',
  '.markdownlint.yaml',
  '.markdownlint.yml',
  '.markdownlint.cjs',
  '.markdownlint.mjs',
}

M.default_config = vim.fs.joinpath(vim.fn.stdpath 'config', 'markdownlint', 'default.markdownlint-cli2.jsonc')

---@param dir string|nil
---@return string
function M.config_for(dir)
  if dir and dir ~= '' then
    local found = vim.fs.find(PROJECT_CONFIGS, { path = dir, upward = true, limit = 1 })
    if found[1] then return found[1] end
  end
  return M.default_config
end

return M
