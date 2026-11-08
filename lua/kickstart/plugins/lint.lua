-- Linting

vim.pack.add { 'https://github.com/mfussenegger/nvim-lint' }

local lint = require 'lint'
lint.linters_by_ft = {
  markdown = { 'markdownlint' }, -- Make sure to install `markdownlint` via mason / npm
}

-- Low-noise global config shared by every Markdown file: it disables purely
-- cosmetic/opinionated rules (MD060 table pipe spacing is the noisiest one,
-- MD013 line length, MD033 inline HTML, MD036 emphasis-as-heading, MD041
-- first-line heading). Project-level configs are still merged on top.
local markdownlint_config = vim.fs.joinpath(vim.fn.stdpath 'config', '.markdownlint.json')
if vim.uv.fs_stat(markdownlint_config) then lint.linters.markdownlint.args = { '--stdin', '--config', markdownlint_config } end

-- To allow other plugins to add linters to require('lint').linters_by_ft,
-- instead set linters_by_ft like this:
-- lint.linters_by_ft = lint.linters_by_ft or {}
-- lint.linters_by_ft['markdown'] = { 'markdownlint' }
--
-- However, note that this will enable a set of default linters,
-- which will cause errors unless these tools are available:
-- {
--   clojure = { "clj-kondo" },
--   dockerfile = { "hadolint" },
--   inko = { "inko" },
--   janet = { "janet" },
--   json = { "jsonlint" },
--   markdown = { "vale" },
--   rst = { "vale" },
--   ruby = { "ruby" },
--   terraform = { "tflint" },
--   text = { "vale" }
-- }
--
-- You can disable the default linters by setting their filetypes to nil:
-- lint.linters_by_ft['clojure'] = nil
-- lint.linters_by_ft['dockerfile'] = nil
-- lint.linters_by_ft['inko'] = nil
-- lint.linters_by_ft['janet'] = nil
-- lint.linters_by_ft['json'] = nil
-- lint.linters_by_ft['markdown'] = nil
-- lint.linters_by_ft['rst'] = nil
-- lint.linters_by_ft['ruby'] = nil
-- lint.linters_by_ft['terraform'] = nil
-- lint.linters_by_ft['text'] = nil

-- Create autocommand which carries out the actual linting
-- on the specified events.
local lint_augroup = vim.api.nvim_create_augroup('lint', { clear = true })
vim.api.nvim_create_autocmd({ 'BufEnter', 'BufWritePost', 'InsertLeave' }, {
  group = lint_augroup,
  callback = function()
    -- Only run the linter in buffers that you can modify in order to
    -- avoid superfluous noise, notably within the handy LSP pop-ups that
    -- describe the hovered symbol using Markdown.
    if vim.bo.modifiable then lint.try_lint() end
  end,
})

-- Run `markdownlint --fix` on the current file to auto-fix everything the
-- linter knows how to fix (tables, lists, fences, spacing...). Rules with no
-- automatic fix (e.g. MD060) are muted in `.markdownlint.json` instead.
vim.api.nvim_create_user_command('MarkdownlintFix', function()
  if vim.bo.filetype ~= 'markdown' then
    vim.notify('MarkdownlintFix: current buffer is not Markdown', vim.log.levels.WARN)
    return
  end

  local file = vim.api.nvim_buf_get_name(0)
  if file == '' then
    vim.notify('MarkdownlintFix: save the buffer first', vim.log.levels.WARN)
    return
  end

  vim.cmd 'silent write'

  local linter = lint.linters.markdownlint
  local cmd = { linter.cmd or 'markdownlint', '--fix' }
  if vim.uv.fs_stat(markdownlint_config) then vim.list_extend(cmd, { '--config', markdownlint_config }) end
  table.insert(cmd, file)

  local result = vim.system(cmd, { text = true }):wait()
  vim.cmd 'silent edit!'

  if result.code == 0 then
    vim.notify('markdownlint --fix: all issues fixed', vim.log.levels.INFO)
  elseif result.code == 1 then
    vim.notify('markdownlint --fix: fixed what it could, the rest needs manual attention', vim.log.levels.WARN)
  else
    vim.notify('markdownlint --fix failed: ' .. (result.stderr or 'unknown error'), vim.log.levels.ERROR)
  end

  vim.schedule(function() lint.try_lint() end)
end, { desc = 'Run markdownlint --fix on the current Markdown file' })

vim.keymap.set('n', '<leader>lm', '<cmd>MarkdownlintFix<CR>', { desc = '[L]int [M]arkdown: fix current file' })
require('which-key').add { { '<leader>l', group = '[L]int' } }
