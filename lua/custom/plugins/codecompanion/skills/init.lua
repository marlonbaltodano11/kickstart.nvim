-- CodeCompanion skills: merges the modular skill files.

local M = {}

local skill_files = {
  'custom.plugins.codecompanion.skills.review',
  'custom.plugins.codecompanion.skills.refactor',
  'custom.plugins.codecompanion.skills.test',
  'custom.plugins.codecompanion.skills.architect',
}

for _, modpath in ipairs(skill_files) do
  local ok, result = pcall(require, modpath)
  if ok and type(result) == 'table' then
    for name, skill_spec in pairs(result) do
      M[name] = skill_spec
    end
  else
    vim.notify('CodeCompanion skill not loaded (' .. modpath .. '): ' .. tostring(result), vim.log.levels.WARN)
  end
end

return M
