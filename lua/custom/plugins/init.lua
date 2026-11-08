-- Personal plugins configured for Kickstart's vim.pack workflow.

local function add(url)
  vim.pack.add { url }
end

-- CodeCompanion and its integrations.
add 'https://github.com/olimorris/codecompanion.nvim'
add 'https://github.com/ravitemer/codecompanion-history.nvim'
add 'https://github.com/stevearc/dressing.nvim'

require('codecompanion').setup {
  adapters = {
    http = require('custom.plugins.codecompanion.adapters'),
    acp = require('custom.plugins.codecompanion.acp'),
  },
  interactions = require('custom.plugins.codecompanion.interactions'),
  rules = require('custom.plugins.codecompanion.rules'),
  prompt_library = vim.tbl_deep_extend(
    'force',
    require('custom.plugins.codecompanion.prompts'),
    require('custom.plugins.codecompanion.skills')
  ),
  extensions = require('custom.plugins.codecompanion.extensions'),
}

local codecompanion_keys = require('custom.plugins.codecompanion.keymaps')
for _, mapping in ipairs(codecompanion_keys) do
  vim.keymap.set(mapping.mode or 'n', mapping[1], mapping[2], { desc = mapping.desc })
end

-- AI code completion (ghost text) with minuet.
add 'https://github.com/milanglacier/minuet-ai.nvim'
require('custom.plugins.minuet').setup()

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
local git_conflict = require('git-conflict')
git_conflict.setup {
  default_commands = false,
  default_mappings = false,
  disable_diagnostics = false,
}

local conflict_mappings = {
  { { 'n', 'v' }, '<leader>ho', function() git_conflict.choose('ours') end, 'Keep ours' },
  { { 'n', 'v' }, '<leader>ht', function() git_conflict.choose('theirs') end, 'Keep theirs' },
  { { 'n', 'v' }, '<leader>h2', function() git_conflict.choose('both') end, 'Keep both' },
  { { 'n', 'v' }, '<leader>h0', function() git_conflict.choose('none') end, 'Keep neither' },
  { 'n', ']x', function() git_conflict.find_next('ours') end, 'Next conflict' },
  { 'n', '[x', function() git_conflict.find_prev('ours') end, 'Previous conflict' },
}

local function set_conflict_mappings(bufnr)
  for _, mapping in ipairs(conflict_mappings) do
    vim.keymap.set(mapping[1], mapping[2], mapping[3], {
      buffer = bufnr,
      silent = true,
      desc = 'Git Conflict: ' .. mapping[4],
    })
  end
end

local function clear_conflict_mappings(bufnr)
  for _, mapping in ipairs(conflict_mappings) do
    for _, mode in ipairs(type(mapping[1]) == 'table' and mapping[1] or { mapping[1] }) do
      pcall(vim.keymap.del, mode, mapping[2], { buffer = bufnr })
    end
  end
end

local conflict_group = vim.api.nvim_create_augroup('CustomGitConflictMappings', { clear = true })
vim.api.nvim_create_autocmd('User', {
  group = conflict_group,
  pattern = 'GitConflictDetected',
  callback = function(args)
    local bufnr = args.buf or vim.api.nvim_get_current_buf()
    set_conflict_mappings(bufnr)
  end,
})
vim.api.nvim_create_autocmd('User', {
  group = conflict_group,
  pattern = 'GitConflictResolved',
  callback = function(args)
    clear_conflict_mappings(args.buf or vim.api.nvim_get_current_buf())
  end,
})

-- Debugging (nvim-dap).
add 'https://github.com/mfussenegger/nvim-dap'
add 'https://github.com/rcarriga/nvim-dap-ui'
add 'https://github.com/nvim-neotest/nvim-nio'
add 'https://github.com/theHamsta/nvim-dap-virtual-text'

local dap = require('dap')
local dapui = require('dapui')
dapui.setup {}
require('nvim-dap-virtual-text').setup {}

dap.listeners.after.event_initialized['dapui_config'] = dapui.open
dap.listeners.before.event_terminated['dapui_config'] = dapui.close
dap.listeners.before.event_exited['dapui_config'] = dapui.close

-- Adapta la extensión del binario dinámicamente según el SO
local netcoredbg_bin = vim.fn.has('win32') == 1 and 'netcoredbg.exe' or 'netcoredbg'
dap.adapters.coreclr = {
  type = 'executable',
  command = netcoredbg_bin,
  args = { '--interpreter=vscode' },
  -- En Windows el hijo debe quedar conectado; de lo contrario netcoredbg
  -- queda huérfano y el DAP se cae al terminar la sesión.
  options = { detached = vim.fn.has('win32') ~= 1 },
}
dap.configurations.cs = {}

-- C# project and test workflow (easy-dotnet).
add 'https://github.com/GustavEikaas/easy-dotnet.nvim'
local dotnet = require('easy-dotnet')
local capabilities = vim.lsp.protocol.make_client_capabilities()
local has_blink, blink = pcall(require, 'blink.cmp')

if has_blink and blink.get_lsp_capabilities then
  capabilities = blink.get_lsp_capabilities(capabilities)
end

dotnet.setup {
  managed_terminal = { auto_hide = true, auto_hide_delay = 2000 },
  lsp = {
    enabled = true,
    preload_roslyn = true,
    roslynator_enabled = true,
    easy_dotnet_analyzer_enabled = true,
    config = { capabilities = capabilities },
  },
  debugger = { adapter_name = 'coreclr', console = 'integratedTerminal' },
  test_runner = { auto_start_testrunner = false, viewmode = 'float', neotest_integration = false },
  set_fold_expr = false,
  auto_refresh_codelens = false,

  csproj_mappings = true,
  fsproj_mappings = true,
}

-- Mapeos estandarizados para C#
vim.keymap.set('n', '<leader>cr', '<cmd>Dotnet run profile Development<cr>', { desc = '[C]sharp [R]un' })
vim.keymap.set('n', '<leader>cs', '<cmd>Dotnet select_project<cr>', { desc = '[C]sharp [S]elect Project' })
vim.keymap.set('n', '<leader>cb', '<cmd>Dotnet build quickfix<cr>', { desc = '[C]sharp [B]uild' })
vim.keymap.set('n', '<leader>cR', '<cmd>Dotnet restore<cr>', { desc = '[C]sharp [R]estore' })
vim.keymap.set('n', '<leader>cC', '<cmd>Dotnet clean<cr>', { desc = '[C]sharp [C]lean' })
vim.keymap.set('n', '<leader>cat', '<cmd>Dotnet test<cr>', { desc = '[C]sharp [T]est' })
vim.keymap.set({ 'n', 'v', 't' }, '<leader>cT', '<cmd>Dotnet terminal toggle<CR>', { desc = '[C]sharp [T]erminal Toggle' })

-- Navigation and diagnostics.
add 'https://github.com/folke/flash.nvim'
add 'https://github.com/folke/trouble.nvim'
require('custom.plugins.flash').setup()
require('custom.plugins.trouble').setup()

-- Git integration (Fugitive) y búsqueda en archivos ignorados por git.
add 'https://github.com/tpope/vim-fugitive'
add 'https://github.com/junegunn/fzf.vim'
add 'https://github.com/junegunn/fzf'
vim.keymap.set('n', '<leader>hB', function() vim.cmd 'Git blame' end, { desc = 'git [B]lame file (Fugitive)' })

-- PR-style side-by-side diffs and history (diffview.nvim + <leader>g keymaps).
require 'custom.plugins.diffview'

-- Testing Framework (Neotest).
add 'https://github.com/nvim-neotest/neotest'
add 'https://github.com/CitizenHarris/neotest-dotnet'
require('custom.plugins.neotest').setup()

-- Tab management (tabby.nvim + keymaps).
require 'custom.plugins.tabs'
