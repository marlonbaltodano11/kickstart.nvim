vim.api.nvim_create_user_command('Bash', function()
  vim.fn.jobstart({
    vim.g.git_bash_path,
    '--login',
    '-i',
  }, { term = true })

  vim.cmd 'startinsert'
end, {})

vim.api.nvim_create_user_command('SqlDB2', function()
  require('conform').formatters.sql_formatter = {
    args = { '-l', 'db2i' },
  }
  print 'SQL Formatter switched to: DB2 (AS400)'
end, { desc = 'Switch SQL formatter dialect to DB2' })

vim.api.nvim_create_user_command('SqlPostgres', function()
  require('conform').formatters.sql_formatter = {
    args = { '-l', 'postgresql' },
  }
  print 'SQL Formatter switched to: PostgreSQL'
end, { desc = 'Switch SQL formatter dialect to PostgreSQL' })

vim.api.nvim_create_user_command('FormatDebug', function()
  local conform = require 'conform'
  local buf = vim.api.nvim_get_current_buf()
  local ft = vim.bo[buf].filetype
  local lines = { ('filetype=%s'):format(ft == '' and 'none' or ft) }
  for _, info in ipairs(conform.list_formatters_to_run(buf)) do
    lines[#lines + 1] = ('%s available=%s cmd=%s %s'):format(info.name, info.available, info.command or '?', info.available_msg or '')
  end
  vim.notify(table.concat(lines, '\n'), vim.log.levels.INFO)
end, { desc = 'Show conform formatters for this buffer' })
