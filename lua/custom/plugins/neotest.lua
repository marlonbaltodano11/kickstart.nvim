-- Pin maintained fork: Issafalcon/neotest-dotnet breaks on neovim 0.12 + neotest 5.18+.
vim.pack.add {
  { src = 'https://github.com/CitizenHarris/neotest-dotnet.git', name = 'neotest-dotnet' },
  'https://github.com/nvim-neotest/neotest',
  'https://github.com/nvim-neotest/nvim-nio',
}

local neotest_lib = require 'neotest.lib'

-- neotest core stores and compares roots with `lib.files.sep` (backslash on
-- Windows). `vim.fs.normalize` returns forward slashes, so every path handed
-- back to neotest must be re-normalized to the native separator or
-- `vim.startswith(root, root .. sep)` checks silently fail and neotest
-- re-scans the whole tree.
local NEOTEST_SEP = neotest_lib.files.sep

---@param path string
---@return string
local function to_neotest_path(path)
  local normalized = vim.fs.normalize(vim.fn.fnamemodify(path, ':p'))
  if NEOTEST_SEP == '\\' then return (normalized:gsub('/', '\\')) end
  return normalized
end

local DIRECTORY_EXCLUDES = {
  bin = true,
  obj = true,
  ['.git'] = true,
  ['.vs'] = true,
  ['.idea'] = true,
  node_modules = true,
  TestResults = true,
  artifacts = true,
  packages = true,
  ['.nuget'] = true,
  dist = true,
  build = true,
  coverage = true,
  ['.worktrees'] = true,
  ['.cache'] = true,
  logs = true,
}

local dotnet_paths = require 'custom.dotnet-paths'
local canonical = dotnet_paths.canonical
-- Guards against a parent folder full of unrelated repositories being treated
-- as one giant project.
local is_dotnet_workspace = dotnet_paths.is_dotnet_workspace

-- `filter_dir` runs for every directory neotest walks, always with the same
-- root; the answer only changes when the cwd (and therefore the roots) change.
---@type table<string, boolean>
local workspace_by_root = {}

---@param root string
---@return boolean
local function root_is_workspace(root)
  local cached = workspace_by_root[root]
  if cached == nil then
    cached = is_dotnet_workspace(root)
    workspace_by_root[root] = cached
  end
  return cached
end

---@param path string
---@return string
local function to_neotest_native(path) return to_neotest_path(canonical(path)) end

local dotnet_adapter = require 'neotest-dotnet' {
  discovery_root = 'project',
  -- The DLL-launch strategy for MTP projects is injected per spec by
  -- `custom.neotest-dotnet-mtp` (`patch_dap_build_spec`); the adapter ignores
  -- a `strategy` key here.
  dap = {
    adapter_name = 'coreclr',
  },
}

-- Keep the adapter's .csproj root, but never let it escape above Neovim's cwd
-- (an upward scan there ends up in nvim-data and pulls in every unrelated
-- project on the machine).
--
-- When Neovim was started in a multi-repo parent folder the adapter has no valid
-- root to report: returning the parent would make neotest scan every child
-- repository on the main loop. In that case we return nil so the client falls
-- back to per-buffer discovery only.
local original_root = dotnet_adapter.root
dotnet_adapter.root = function(path)
  if not path or path == '' then return nil end
  local root = original_root(to_neotest_native(path))
  if not root then return nil end

  local root_norm = canonical(root)
  local cwd_norm = canonical(vim.fn.getcwd())

  local inside_cwd = root_norm == cwd_norm or vim.startswith(root_norm, cwd_norm .. '/')
  if inside_cwd then return to_neotest_native(root_norm) end

  local walked_above_cwd = vim.startswith(cwd_norm, root_norm .. '/')
  if walked_above_cwd then
    -- The scan walked above the cwd. Only clamp when the cwd itself is a real
    -- workspace; otherwise refuse (nil) instead of adopting the parent folder.
    if is_dotnet_workspace(cwd_norm) then return to_neotest_native(cwd_norm) end
    return nil
  end

  -- `path` belongs to another directory tree (e.g. a sibling repo open in a
  -- buffer); keep its own root only if it is a real .NET workspace.
  if is_dotnet_workspace(root_norm) then return to_neotest_native(root_norm) end
  return nil
end

-- Patch the same build-spec-utils table the adapter already holds.
-- Do not nil package.loaded: that creates a second module, and --logger (VSTest)
-- stays on the live command that MTP rejects.
require('custom.neotest-dotnet-mtp').apply()

-- Hybrid discovery (option A):
--   * Inside a real .NET workspace: enabled, bounded to that workspace.
--   * Started in a parent folder that only contains repositories: disabled, so
--     neotest only parses the test files you actually open instead of walking
--     every sibling repo on the UI thread.
local cwd_is_workspace = is_dotnet_workspace(vim.fn.getcwd())

-- `:cd` between a repo and a parent folder changes the right discovery mode.
-- Register BEFORE `neotest.setup()` so this handler runs ahead of neotest's
-- own `DirChanged` autocmd (`_update_adapters`), updating both the fallback
-- `config.discovery.enabled` and known `config.projects` entries before
-- neotest inspects them.
vim.api.nvim_create_autocmd('DirChanged', {
  group = vim.api.nvim_create_augroup('custom-neotest-discovery', { clear = true }),
  callback = function(args)
    if vim.v.event.scope == 'window' then return end
    workspace_by_root = {}
    local dir = args.file or vim.fn.getcwd()
    local dir_is_workspace = is_dotnet_workspace(dir)

    local ok_cfg, neotest_cfg = pcall(require, 'neotest.config')
    if ok_cfg and neotest_cfg and neotest_cfg.discovery then neotest_cfg.discovery.enabled = dir_is_workspace end

    local roots, ordered = {}, {}

    ---@param root string|nil
    local function add_root(root)
      if not root or root == '' or roots[root] then return end
      roots[root] = true
      ordered[#ordered + 1] = root
    end

    add_root(to_neotest_native(dir))
    if ok_cfg and neotest_cfg and type(neotest_cfg.projects) == 'table' then
      for existing_root in pairs(neotest_cfg.projects) do
        add_root(existing_root)
      end
    end
    for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_loaded(bufnr) then
        local buf_name = vim.api.nvim_buf_get_name(bufnr)
        if buf_name ~= '' then add_root(dotnet_adapter.root(buf_name)) end
      end
    end

    local ok_nt, nt = pcall(require, 'neotest')
    if ok_nt and nt and nt.setup_project then
      for _, root in ipairs(ordered) do
        pcall(nt.setup_project, root, {
          discovery = { enabled = is_dotnet_workspace(root) },
        })
      end
    end
  end,
})

require('neotest').setup {
  adapters = {
    dotnet_adapter,
  },
  discovery = {
    enabled = cwd_is_workspace,
    concurrent = 1,
    filter_dir = function(name, _, root)
      if DIRECTORY_EXCLUDES[name] then return false end
      -- Safety net: never recurse into a directory that is not part of a .NET
      -- workspace. This is what stops a parent folder from crawling children.
      if root and not root_is_workspace(root) then return false end
      return true
    end,
  },
  floating = {
    border = 'rounded',
    max_height = 0.85,
    max_width = 0.9,
  },
  summary = {
    enabled = true,
    follow = true,
    expand_errors = true,
    animated = false,
  },
  status = {
    enabled = true,
    signs = true,
    virtual_text = true,
  },
  diagnostic = {
    enabled = true,
  },
  output = {
    enabled = true,
    open_on_run = 'short',
  },
  output_panel = {
    enabled = true,
  },
  quickfix = {
    enabled = true,
    open = false,
  },
}

local neotest = require 'neotest'
local opts = function(desc) return { desc = desc, silent = true } end
vim.keymap.set('n', '<leader>tr', function() neotest.run.run() end, opts '[T]est [R]un nearest')
vim.keymap.set('n', '<leader>tf', function() neotest.run.run(vim.fn.expand '%:p') end, opts '[T]est [F]ile')
vim.keymap.set('n', '<leader>td', function() neotest.run.run { strategy = 'dap' } end, opts '[T]est [D]ebug nearest')
vim.keymap.set('n', '<leader>tF', function() neotest.run.run { vim.fn.expand '%:p', strategy = 'dap' } end, opts '[T]est debug [F]ile')
vim.keymap.set('n', '<leader>tl', function() neotest.run.run_last() end, opts '[T]est run [L]ast')
vim.keymap.set('n', '<leader>tL', function() neotest.run.run_last { strategy = 'dap' } end, opts '[T]est debug [L]ast')
vim.keymap.set('n', '<leader>ts', function() neotest.summary.toggle() end, opts '[T]est [S]ummary')
vim.keymap.set('n', '<leader>to', function() neotest.output.open { enter = true } end, opts '[T]est [O]utput float')
vim.keymap.set('n', '<leader>tO', function() neotest.output_panel.toggle() end, opts '[T]est [O]utput panel')
vim.keymap.set('n', '<leader>tw', function() neotest.watch.toggle() end, opts '[T]est [W]atch nearest')
vim.keymap.set('n', '<leader>tx', function() neotest.run.stop() end, opts '[T]est stop')
vim.keymap.set('n', ']t', function() neotest.jump.next { status = 'failed' } end, opts 'Next failed test')
vim.keymap.set('n', '[t', function() neotest.jump.prev { status = 'failed' } end, opts 'Previous failed test')
