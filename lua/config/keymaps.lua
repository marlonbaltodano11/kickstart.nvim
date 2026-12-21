-- File operations (rename/create/move by editing text). Tree browse stays on `\`.
vim.keymap.set('n', '<leader>e', function()
  local MiniFiles = require 'mini.files'
  if MiniFiles.close() ~= nil then return end

  local name = vim.api.nvim_buf_get_name(0)
  local path = vim.fn.getcwd()
  if name ~= '' and not name:match '^%w+://' then
    if vim.fn.filereadable(name) == 1 or vim.fn.isdirectory(name) == 1 then path = name end
  end

  MiniFiles.open(path, false)
end, { desc = 'File ops (mini.files)' })

-- Pin a small set of files (test + handler) and jump between them.
vim.keymap.set('n', '<leader>vv', function() require('mini.visits').add_label 'core' end, { desc = '[V]isit add to core' })

vim.keymap.set('n', '<leader>vV', function() require('mini.visits').remove_label 'core' end, { desc = '[V]isit remove from core' })

vim.keymap.set('n', '<leader>vc', function() require('mini.visits').select_path(nil, { filter = 'core' }) end, { desc = '[V]isit select [C]ore (cwd)' })

vim.keymap.set('n', '<leader>vr', function()
  local visits = require 'mini.visits'
  visits.select_path(vim.fn.getcwd(), {
    sort = visits.gen_sort.default { recency_weight = 1 },
  })
end, { desc = '[V]isit [R]ecent (cwd)' })

vim.keymap.set('n', ']v', function()
  local visits = require 'mini.visits'
  visits.iterate_paths('forward', vim.fn.getcwd(), {
    filter = 'core',
    sort = visits.gen_sort.default { recency_weight = 1 },
    wrap = true,
  })
end, { desc = 'Next core visit' })

vim.keymap.set('n', '[v', function()
  local visits = require 'mini.visits'
  visits.iterate_paths('backward', vim.fn.getcwd(), {
    filter = 'core',
    sort = visits.gen_sort.default { recency_weight = 1 },
    wrap = true,
  })
end, { desc = 'Previous core visit' })

-- PowerShell 7 with the user profile (Starship, posh-git, PSReadLine). -NoLogo skips the banner.
local term_buf = nil
local term_win = nil

local function get_shell_command()
  if vim.fn.has 'win32' == 1 then return {
    vim.g.pwsh_path,
    '-NoLogo',
  } end

  return {
    vim.o.shell,
  }
end

local function toggle_terminal()
  if term_win and vim.api.nvim_win_is_valid(term_win) then
    vim.api.nvim_win_hide(term_win)
  else
    vim.cmd 'botright 15split'
    term_win = vim.api.nvim_get_current_win()

    if term_buf and vim.api.nvim_buf_is_valid(term_buf) then
      vim.api.nvim_win_set_buf(term_win, term_buf)
    else
      vim.cmd 'enew'
      term_buf = vim.api.nvim_get_current_buf()

      vim.fn.jobstart(get_shell_command(), { term = true })

      vim.wo[term_win].number = false
      vim.wo[term_win].relativenumber = false
      vim.wo[term_win].signcolumn = 'no'
    end
    vim.cmd 'startinsert'
  end
end

vim.keymap.set('n', '<leader>`', toggle_terminal, { desc = 'Toggle Terminal' })
vim.keymap.set('t', '<leader>`', function()
  local escape_key = vim.api.nvim_replace_termcodes('<C-\\><C-n>', true, false, true)
  vim.api.nvim_feedkeys(escape_key, 'n', false)
  toggle_terminal()
end, { desc = 'Toggle Terminal' })

-- VS-style code actions (Ctrl+. in the IDE).
vim.keymap.set({ 'n', 'v' }, '<leader>.', vim.lsp.buf.code_action, { desc = 'Code Action' })

vim.keymap.set({ 'n', 'v' }, '<A-ScrollWheelUp>', '5zh', { desc = 'Scroll left' })
vim.keymap.set({ 'n', 'v' }, '<A-ScrollWheelDown>', '5zl', { desc = 'Scroll right' })

vim.keymap.set('n', '<A-Up>', '<cmd>m .-2<CR>==', { desc = 'Move line up' })
vim.keymap.set('n', '<A-Down>', '<cmd>m .+1<CR>==', { desc = 'Move line down' })
vim.keymap.set('v', '<A-Up>', ":m '<-2<CR>gv=gv", { desc = 'Move selection up' })
vim.keymap.set('v', '<A-Down>', ":m '>+1<CR>gv=gv", { desc = 'Move selection down' })

-- Yank the diagnostic under the cursor
vim.keymap.set('n', '<leader>yd', function()
  local diagnostics = vim.diagnostic.get(0, {
    lnum = vim.api.nvim_win_get_cursor(0)[1] - 1,
  })

  if #diagnostics == 0 then
    vim.notify('No diagnostics found under cursor', vim.log.levels.INFO)
    return
  end

  local messages = {}
  for _, diag in ipairs(diagnostics) do
    table.insert(messages, diag.message)
  end

  local full_message = table.concat(messages, '\n---\n')
  vim.fn.setreg('+', full_message)
  vim.notify('Copied ' .. #diagnostics .. ' diagnostic(s) to clipboard', vim.log.levels.INFO)
end, { desc = '[Y]ank Diagnostic' })

-- Yank the absolute path of the currently open file
vim.keymap.set('n', '<leader>yp', function()
  local path = vim.fn.expand '%:p'
  vim.fn.setreg('+', path)
  vim.notify('Copied absolute path: ' .. path, vim.log.levels.INFO)
end, { desc = '[Y]ank Absolute [P]ath' })

-- Yank the relative path of the currently open file
vim.keymap.set('n', '<leader>yr', function()
  local path = vim.fn.expand '%'
  vim.fn.setreg('+', path)
  vim.notify('Copied relative path: ' .. path, vim.log.levels.INFO)
end, { desc = '[Y]ank [R]elative Path' })

vim.keymap.set('v', '<', '<gv', { desc = 'Indent left (keep selection)' })
vim.keymap.set('v', '>', '>gv', { desc = 'Indent right (keep selection)' })

-- Reveal currently open file in neotree
-- vim.keymap.set('n', '<leader>rf', ':Neotree action=focus reveal<CR>', { desc = '[R]eveal and [F]ocus in NeoTree' })
-- vim.keymap.set('n', '<leader>rs', ':Neotree action=show reveal<CR>', { desc = '[R]eveal and [S]how (no focus)' })

-- Open the <cfile> under the cursor with the default OS handler.
-- Overrides the built-in gx (vim._core.defaults), which waits 1000ms on
-- `cmd.exe /c start` and reports a bogus "timeout (124)". See lua/config/open.lua.
local opener = require 'config.open'
vim.keymap.set('n', 'gx', function() opener.open() end, { desc = 'Open file/URL under cursor (default app)' })
vim.keymap.set('x', 'gx', function() opener.open_selection() end, { desc = 'Open selection as file/URL (default app)' })
-- `gx` needs a URL/path under the cursor; `gX` opens the file you are editing.
vim.keymap.set('n', 'gX', function() opener.open_current() end, { desc = 'Open current file (default app)' })

-- Jump to the NEXT ERROR
vim.keymap.set('n', ']e', function() vim.diagnostic.jump { count = 1, severity = vim.diagnostic.severity.ERROR } end, { desc = 'Jump to next error' })

-- Jump to the PREVIOUS ERROR
vim.keymap.set('n', '[e', function() vim.diagnostic.jump { count = -1, severity = vim.diagnostic.severity.ERROR } end, { desc = 'Jump to previous error' })

-- Easy Dotnet commands (not Neotest):
vim.keymap.set('n', '<leader>cr', '<cmd>Dotnet run profile Development<cr>', { desc = '[C]sharp [R]un' })
vim.keymap.set('n', '<leader>cs', '<cmd>Dotnet select_project<cr>', { desc = '[C]sharp [S]elect Project' })
vim.keymap.set('n', '<leader>cb', '<cmd>Dotnet build quickfix<cr>', { desc = '[C]sharp [B]uild' })
vim.keymap.set('n', '<leader>cR', '<cmd>Dotnet restore<cr>', { desc = '[C]sharp [R]estore' })
vim.keymap.set('n', '<leader>cC', '<cmd>Dotnet clean<cr>', { desc = '[C]sharp [C]lean' })
vim.keymap.set({ 'n', 'v', 't' }, '<leader>cT', '<cmd>Dotnet terminal toggle<CR>', { desc = '[C]sharp [T]erminal Toggle' })

-------------------------------------------------------------------------------------------------------
-------------------[DEBUGGING KEYMAPS SECTION]------------------------
-------------------------------------------------------------------------------------------------------
vim.keymap.set('n', '<F5>', function() require('dap').continue() end, { desc = 'Start/Continue Debugging' })

vim.keymap.set('n', '<F9>', function() require('dap').step_into() end, { desc = 'Step Into' })

vim.keymap.set('n', '<F10>', function() require('dap').step_over() end, { desc = 'Step Over' })

vim.keymap.set('n', '<F12>', function() require('dap').step_out() end, { desc = 'Step Out' })

vim.keymap.set('n', '<F7>', function() require('dapui').toggle() end, { desc = 'Toggle DAP UI' })

vim.keymap.set('n', '<leader>b', function() require('dap').toggle_breakpoint() end, { desc = 'Toggle breakpoint' })

vim.keymap.set('n', '<leader>B', function() require('dap').set_breakpoint(vim.fn.input 'Breakpoint condition: ') end, { desc = 'Add conditional breakpoint' })

vim.keymap.set('n', '<leader>dq', function()
  require('dap').terminate()
  require('dapui').close()
end, { desc = '[D]ebug [Q]uit (terminate + close UI)' })

vim.keymap.set('n', '<leader>dr', function() require('dap').restart() end, { desc = '[D]ebug [R]estart' })

vim.keymap.set('n', '<leader>de', function() require('dap').repl.open() end, { desc = '[D]ebug R[E]PL' })

vim.keymap.set('n', '<leader>dh', function() require('dap.ui.widgets').hover() end, { desc = '[D]ebug [H]over Variables' })

vim.keymap.set('n', '<leader>ds', function()
  local widgets = require 'dap.ui.widgets'
  widgets.centered_float(widgets.scopes)
end, { desc = '[D]ebug [S]copes' })

-- Run to cursor: the C# "put the cursor on the line and stop there" workflow.
vim.keymap.set('n', '<leader>dc', function() require('dap').run_to_cursor() end, { desc = '[D]ebug run to [C]ursor' })

-- Repeat the previous debug configuration (e.g. the last test you debugged).
vim.keymap.set('n', '<leader>dl', function() require('dap').run_last() end, { desc = '[D]ebug run [L]ast' })

vim.keymap.set('n', '<leader>dp', function() require('dap').pause() end, { desc = '[D]ebug [P]ause' })

vim.keymap.set('n', '<leader>dx', function() require('dap').clear_breakpoints() end, { desc = '[D]ebug clear breakpoints' })

vim.keymap.set(
  'n',
  '<leader>dL',
  function() require('dap').set_breakpoint(nil, nil, vim.fn.input 'Log point message: ') end,
  { desc = '[D]ebug set [L]og point' }
)

vim.keymap.set('n', '<leader>du', function() require('dapui').toggle() end, { desc = '[D]ebug toggle [U]I' })
-------------------------------------------------------------------------------------------------------
-------------------[END]------------------------
-------------------------------------------------------------------------------------------------------

-------------------------------------------------------------------------------------------------------
-------------------[CLIPBOARD KEYMAPS]----------------------
-------------------------------------------------------------------------------------------------------
-- unnamedplus is off. Bare y/p use Windows (`+`). Named registers (`"ay`, `"ap`) stay native.
local function clipboard_op(op)
  return function()
    if vim.v.register == '"' then return '"+' .. op end
    return op
  end
end

vim.keymap.set({ 'n', 'v' }, 'y', clipboard_op 'y', { expr = true, desc = 'Yank (system clipboard)' })
vim.keymap.set({ 'n', 'v' }, 'Y', clipboard_op 'Y', { expr = true, desc = 'Yank to end of line (system clipboard)' })
vim.keymap.set({ 'n', 'v' }, 'p', clipboard_op 'p', { expr = true, desc = 'Paste after (system clipboard)' })
vim.keymap.set({ 'n', 'v' }, 'P', clipboard_op 'P', { expr = true, desc = 'Paste before (system clipboard)' })

-- Vim sends deletes smaller than a line to "- and never shifts them into "1..9,
-- so `gp` after `dw`/`ciw` would paste an older line delete. Shift them here so
-- "1 is always the last delete. Vim's own shifts are detected by "1 changing.
---@param name string
---@return { contents: string[], type: string }
local function read_register(name) return { contents = vim.fn.getreg(name, 1, true), type = vim.fn.getregtype(name) } end

local last_numbered = nil
vim.api.nvim_create_autocmd({ 'VimEnter', 'TextYankPost' }, {
  group = vim.api.nvim_create_augroup('config-delete-history', { clear = true }),
  callback = function(args)
    local current = read_register '1'
    if args.event == 'TextYankPost' then
      local event = vim.v.event
      local is_delete = event.operator == 'd' or event.operator == 'c'
      if is_delete and event.regname == '' and vim.deep_equal(current, last_numbered) then
        for i = 9, 2, -1 do
          local previous = read_register(tostring(i - 1))
          vim.fn.setreg(tostring(i), previous.contents, previous.type)
        end
        vim.fn.setreg('1', event.regcontents, event.regtype)
        current = read_register '1'
      end
    end
    last_numbered = current
  end,
})

vim.keymap.set({ 'n', 'v' }, 'gp', '"1p', { desc = 'Paste last delete after' })
vim.keymap.set({ 'n', 'v' }, 'gP', '"1P', { desc = 'Paste last delete before' })

vim.keymap.set('n', '<leader>sF', function() require('telescope.builtin').find_files { hidden = true, no_ignore = true } end, { desc = '[S]earch ALL [F]iles' })

vim.keymap.set('n', '<leader>ym', 'yam', { remap = true, desc = '[Y]ank around [M]ethod' })
vim.keymap.set('n', '<leader>yi', 'yim', { remap = true, desc = '[Y]ank [I]nside method' })
vim.keymap.set('n', '<leader>yc', 'yac', { remap = true, desc = '[Y]ank around [C]lass' })
