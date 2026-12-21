-- Personal plugins configured for Kickstart's vim.pack workflow.

local function add(url) vim.pack.add { url } end

-- CodeCompanion and its integrations.
add 'https://github.com/olimorris/codecompanion.nvim'
add 'https://github.com/ravitemer/codecompanion-history.nvim'
-- Owns vim.ui.select and vim.ui.input (telescope-ui-select is not installed).
add 'https://github.com/stevearc/dressing.nvim'

local function setup_codecompanion()
  require('codecompanion').setup {
    adapters = {
      http = require 'custom.plugins.codecompanion.adapters',
      acp = require 'custom.plugins.codecompanion.acp',
    },
    interactions = require 'custom.plugins.codecompanion.interactions',
    rules = require 'custom.plugins.codecompanion.rules',
    -- Skills are prompt_library entries with is_slash_cmd. The slash_commands
    -- key is a different API and never registered /review, /refactor, etc.
    prompt_library = vim.tbl_deep_extend('force', require 'custom.plugins.codecompanion.prompts', require 'custom.plugins.codecompanion.skills'),
    extensions = require 'custom.plugins.codecompanion.extensions',
  }
end

-- Setup costs ~140 ms (mostly the `code_review` interaction); running it after
-- VimEnter keeps it off the startup path. The keymaps below only call into
-- CodeCompanion when pressed.
if vim.v.vim_did_enter == 1 then
  setup_codecompanion()
else
  vim.api.nvim_create_autocmd('VimEnter', {
    group = vim.api.nvim_create_augroup('custom-codecompanion-setup', { clear = true }),
    once = true,
    callback = function() vim.schedule(setup_codecompanion) end,
  })
end

local codecompanion_keys = require 'custom.plugins.codecompanion.keymaps'
for _, mapping in ipairs(codecompanion_keys) do
  vim.keymap.set(mapping.mode or 'n', mapping[1], mapping[2], { desc = mapping.desc })
end

-- Code outline.
add 'https://github.com/stevearc/aerial.nvim'
require('aerial').setup {
  layout = { default_direction = 'right', max_width = { 50, 0.2 }, min_width = 30 },
  filter_kind = false,
  show_linenumbers = false,
  nest_under_parents = true,
  collapse_levels = 3,
  sources = { 'treesitter', 'lsp' },
  open_automatic = false,
}
vim.keymap.set('n', '<leader>ao', '<cmd>AerialToggle!<cr>', { desc = 'Aerial (Code Outline)' })
vim.keymap.set('n', ']m', '<cmd>AerialNext<cr>', { desc = 'Next method/symbol' })
vim.keymap.set('n', '[m', '<cmd>AerialPrev<cr>', { desc = 'Previous method/symbol' })

-- Markdown rendering.
add 'https://github.com/MeanderingProgrammer/render-markdown.nvim'
require('render-markdown').setup {}

-- Git conflict helpers.
add 'https://github.com/akinsho/git-conflict.nvim'
require('git-conflict').setup {
  -- The plugin's generated Ex commands contain <Plug>(...), which Neovim
  -- tries to execute as an editor command and reports E492.
  default_commands = false,
  default_mappings = false,
  disable_diagnostics = false,
}

local git_conflict_group = vim.api.nvim_create_augroup('kickstart-git-conflict-maps', { clear = true })
local git_conflict_maps = { '<leader>ho', '<leader>ht', '<leader>h2', '<leader>h0', ']x', '[x' }

vim.api.nvim_create_autocmd('User', {
  group = git_conflict_group,
  pattern = 'GitConflictDetected',
  callback = function(args)
    local bufnr = args.buf > 0 and args.buf or vim.api.nvim_get_current_buf()
    local conflict = require 'git-conflict'
    -- `nowait`: gitsigns maps <leader>htb/<leader>htw on the same buffer, which
    -- would otherwise make <leader>ht wait for 'timeoutlen'.
    local map = function(mode, lhs, rhs, desc) vim.keymap.set(mode, lhs, rhs, { buffer = bufnr, silent = true, nowait = true, desc = desc }) end

    -- Do not use co/ct/cb/c0: those collide with existing maps.
    map({ 'n', 'v' }, '<leader>ho', function() conflict.choose 'ours' end, 'Git conflict: ours')
    map({ 'n', 'v' }, '<leader>ht', function() conflict.choose 'theirs' end, 'Git conflict: theirs')
    map({ 'n', 'v' }, '<leader>h2', function() conflict.choose 'both' end, 'Git conflict: both')
    map({ 'n', 'v' }, '<leader>h0', function() conflict.choose 'none' end, 'Git conflict: none')
    map('n', ']x', function() conflict.find_next 'ours' end, 'Next conflict')
    map('n', '[x', function() conflict.find_prev 'ours' end, 'Previous conflict')
  end,
})

vim.api.nvim_create_autocmd('User', {
  group = git_conflict_group,
  pattern = 'GitConflictResolved',
  callback = function(args)
    local bufnr = args.buf > 0 and args.buf or vim.api.nvim_get_current_buf()
    for _, lhs in ipairs(git_conflict_maps) do
      pcall(vim.keymap.del, 'n', lhs, { buffer = bufnr })
      pcall(vim.keymap.del, 'v', lhs, { buffer = bufnr })
    end
  end,
})

-- Debugging, including the Windows CoreCLR adapter used by easy-dotnet.
add 'https://github.com/mfussenegger/nvim-dap'
add 'https://github.com/rcarriga/nvim-dap-ui'
add 'https://github.com/nvim-neotest/nvim-nio'
add 'https://github.com/theHamsta/nvim-dap-virtual-text'
local dap = require 'dap'
local dapui = require 'dapui'
if vim.fn.has 'win32' == 1 then vim.opt.shellslash = false end

-- Icons that work without a Nerd Font.
local dap_icons = vim.g.have_nerd_font and { expanded = '▾', collapsed = '▸', current_frame = '*' }
  or { expanded = '+', collapsed = '-', current_frame = '*' }

dapui.setup {
  icons = dap_icons,
  floating = { border = 'rounded' },
  controls = {
    enabled = true,
    element = 'repl',
    icons = {
      pause = '⏸',
      play = '▶',
      step_into = '⏎',
      step_over = '⏭',
      step_out = '⏮',
      step_back = 'b',
      run_last = '▶▶',
      terminate = '⏹',
      disconnect = '⏏',
    },
  },
  render = { max_type_length = 80, max_value_lines = 100 },
  layouts = {
    {
      elements = {
        { id = 'scopes', size = 0.35 },
        { id = 'breakpoints', size = 0.20 },
        { id = 'stacks', size = 0.25 },
        { id = 'watches', size = 0.20 },
      },
      size = 40,
      position = 'left',
    },
    {
      elements = {
        { id = 'repl', size = 0.5 },
        { id = 'console', size = 0.5 },
      },
      size = 12,
      position = 'bottom',
    },
  },
}

require('nvim-dap-virtual-text').setup {
  commented = true,
  only_first_definition = true,
  all_frames = false,
}

-- Deliberately NO `before.event_terminated` / `before.event_exited` close
-- handlers: leaving dapui open after a run is what lets you read the exception,
-- the scopes at the failure point, and the console output of the test that just
-- failed. Close it yourself with <F7> (toggle) or <leader>dq (terminate+close).
dap.listeners.after.event_initialized['dapui_config'] = function() dapui.open() end

dap.adapters.coreclr = {
  type = 'executable',
  -- Prefer the PATH entry so a moved/reinstalled netcoredbg keeps working.
  command = vim.fn.exepath 'netcoredbg' ~= '' and vim.fn.exepath 'netcoredbg' or 'netcoredbg.exe',
  args = { '--interpreter=vscode' },
  options = { detached = false },
}
dap.configurations.cs = {}

-- Breakpoint/stop signs. Nerd Font glyphs when available, ASCII otherwise.
local dap_signs = vim.g.have_nerd_font
    and {
      Breakpoint = '',
      BreakpointCondition = '',
      BreakpointRejected = '',
      LogPoint = '',
      Stopped = '',
    }
  or {
    Breakpoint = 'B',
    BreakpointCondition = 'C',
    BreakpointRejected = 'R',
    LogPoint = 'L',
    Stopped = '>',
  }

vim.api.nvim_set_hl(0, 'DapBreak', { fg = '#e51400' })
vim.api.nvim_set_hl(0, 'DapStop', { fg = '#ffcc00' })
vim.api.nvim_set_hl(0, 'DapLog', { fg = '#4ec9b0' })

for kind, text in pairs(dap_signs) do
  local hl = (kind == 'Stopped') and 'DapStop' or ((kind == 'LogPoint') and 'DapLog' or 'DapBreak')
  vim.fn.sign_define('Dap' .. kind, { text = text, texthl = hl, numhl = hl })
end

-- C# project and test workflow.
add 'https://github.com/GustavEikaas/easy-dotnet.nvim'
local dotnet = require 'easy-dotnet'
local capabilities = vim.lsp.protocol.make_client_capabilities()
local has_blink, blink = pcall(require, 'blink.cmp')
if has_blink and blink.get_lsp_capabilities then capabilities = blink.get_lsp_capabilities(capabilities) end
dotnet.setup {
  managed_terminal = { auto_hide = true, auto_hide_delay = 2000 },
  lsp = {
    enabled = true,
    -- Preloading starts Roslyn for the cached solution before any C# buffer is
    -- opened. That is only meaningful when Neovim was started inside a real
    -- .NET workspace; from a parent folder that merely contains repositories it
    -- would boot a Roslyn for the wrong repo.
    preload_roslyn = require('custom.roslyn-workspace').is_dotnet_cwd(),
    roslynator_enabled = true,
    easy_dotnet_analyzer_enabled = true,
    set_fold_expr = false,
    auto_refresh_codelens = false,
    -- Our own watcher (lua/custom/roslyn-workspace.lua) also reacts to
    -- `git pull`. Leaving easy-dotnet's watcher off avoids two clients racing to
    -- restart the same workspace.
    restart_roslyn_on_branch_change = false,
    config = {
      -- easy-dotnet hardcodes on_attach; gd/gr here never ran. LSP maps live on
      -- kickstart LspAttach (gd/grd/grr/gri). Keep blink capabilities for Roslyn.
      capabilities = capabilities,
    },
  },
  debugger = { adapter_name = 'coreclr', console = 'integratedTerminal' },
  -- MTP/NUnit: easy-dotnet RPC runner hangs; tests go through neotest-dotnet.
  test_runner = { auto_start_testrunner = false, viewmode = 'float', neotest_integration = false },
  csproj_mappings = true,
  fsproj_mappings = true,
}

-- Must run after dotnet.setup: it overrides easy-dotnet's root_dir resolver and
-- adds the git pull / branch switch watcher.
require('custom.roslyn-workspace').setup()

-- Official kickstart loads every top-level Lua file in this directory
-- except this init.lua. Keep plugin files self-contained (vim.pack.add + setup).
local plugins_dir = vim.fs.joinpath(vim.fn.stdpath 'config', 'lua', 'custom', 'plugins')
for file_name, file_type in vim.fs.dir(plugins_dir, { follow = true }) do
  if (file_type == 'file' or file_type == 'link') and file_name:match '%.lua$' and file_name ~= 'init.lua' then
    require('custom.plugins.' .. file_name:gsub('%.lua$', ''))
  end
end
