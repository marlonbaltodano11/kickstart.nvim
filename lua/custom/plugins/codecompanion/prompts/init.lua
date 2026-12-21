-- CodeCompanion prompt library: merges the modular prompt files.

local M = {}

local prompts_files = {
  'custom.plugins.codecompanion.prompts.commit',
  'custom.plugins.codecompanion.prompts.pr',
}

for _, modpath in ipairs(prompts_files) do
  local ok, result = pcall(require, modpath)
  if ok and type(result) == 'table' then
    for name, prompt_spec in pairs(result) do
      M[name] = prompt_spec
    end
  else
    vim.notify('CodeCompanion prompt not loaded (' .. modpath .. '): ' .. tostring(result), vim.log.levels.WARN)
  end
end

return M
