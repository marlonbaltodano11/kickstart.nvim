-- Linting

vim.pack.add { 'https://github.com/mfussenegger/nvim-lint' }

local lint = require 'lint'
local markdownlint = require 'custom.markdownlint'

-- Installed through Mason (`:MasonInstall markdownlint-cli2`).
local md_linter = lint.linters['markdownlint-cli2']
md_linter.args = {
  '--config',
  function() return markdownlint.config_for(vim.fs.dirname(vim.api.nvim_buf_get_name(0))) end,
  '-',
}
-- Style findings are hints, not warnings: keep them out of the way of LSP
-- diagnostics (no virtual text, no underline; signs and `[d`/`]d` still work).
lint.linters['markdownlint-cli2'] = require('lint.util').wrap(md_linter, function(diagnostic)
  diagnostic.severity = vim.diagnostic.severity.INFO
  return diagnostic
end)
vim.diagnostic.config({ virtual_text = false, underline = false }, lint.get_namespace 'markdownlint-cli2')

lint.linters_by_ft = {
  markdown = { 'markdownlint-cli2' },
}

local lint_augroup = vim.api.nvim_create_augroup('lint', { clear = true })
vim.api.nvim_create_autocmd({ 'BufEnter', 'BufWritePost', 'InsertLeave' }, {
  group = lint_augroup,
  callback = function(args)
    -- Only real, editable files: LSP hover popups and plugin scratch buffers are
    -- Markdown too and would otherwise be linted.
    if vim.bo[args.buf].modifiable and vim.bo[args.buf].buftype == '' then lint.try_lint() end
  end,
})
