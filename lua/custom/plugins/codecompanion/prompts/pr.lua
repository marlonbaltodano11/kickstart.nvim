-- Prompt: Generate Pull Request description.

--- Repos here target `master`, `main` or `develop`; origin/HEAD knows which.
---@return string
local function base_branch()
  local out = vim.fn.systemlist { 'git', 'symbolic-ref', '--quiet', '--short', 'refs/remotes/origin/HEAD' }
  if vim.v.shell_error == 0 and out[1] and out[1] ~= '' then return vim.trim(out[1]) end
  return 'origin/master'
end

return {
  ['Generate Pull Request'] = {
    strategy = 'chat',
    description = 'Generate a detailed description for a Pull Request',
    opts = {
      short_name = 'pr',
      auto_submit = false,
      is_slash_cmd = false,
    },
    prompts = {
      {
        role = 'system',
        content = [[You are a senior software engineer. Your goal is to write a detailed, professional Pull Request description in Markdown format.
Structure the response with the following sections:
1. **Summary:** A quick overview of the changes.
2. **Key Changes:** A bulleted list of the main modifications.
3. **Motivation and Context:** Why these changes are being made (the problem being solved).
4. **How to Test:** Brief testing instructions.

Use a formal yet approachable tone. Do not include greetings or conversational filler.]],
      },
      {
        role = 'user',
        content = function()
          return '@{run_command} Generate a Pull Request description based on the diff between the current branch and '
            .. base_branch()
            .. ' (`git diff '
            .. base_branch()
            .. '...HEAD`)\n\n'
        end,
      },
    },
  },
}
