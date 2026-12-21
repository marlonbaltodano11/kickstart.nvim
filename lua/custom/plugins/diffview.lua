-- PR-style side-by-side diffs and file/branch history with diffview.nvim.
-- Integrates with Telescope for branch/commit selection.
--
-- Gutter signs (+ ~ _) inside the panes come from custom/diffview-signs.lua.
-- They are NOT taken from gitsigns: `gitsigns.change_base()` (what this file
-- used to call to "sync the base") computes wrong hunks — with its default
-- `linematch = 40` plus the phantom trailing empty line in `compare_text`, a
-- pure 16-line append is reported as 22 changed lines, and in a plain buffer
-- it repaints unrelated lines 1..22 as `~`. Signs are therefore derived from
-- the two panes actually on screen, which is the real intent.

vim.pack.add {
  'https://github.com/sindrets/diffview.nvim',
}

local diffview = require 'diffview'
local diffview_lib = require 'diffview.lib'

---Resolves the merge-base commit between `target_ref` and `HEAD`.
---Falls back to `target_ref` if merge-base cannot be computed.
---@param target_ref string
---@return string
local function get_merge_base(target_ref)
  local out = vim.fn.systemlist { 'git', 'merge-base', target_ref, 'HEAD' }
  if vim.v.shell_error == 0 and out[1] and out[1] ~= '' then return vim.trim(out[1]) end
  return target_ref
end

---Detects the repository's default branch (origin/main, origin/master, main, master, etc.).
---@return string|nil
local function get_default_branch()
  local sym = vim.fn.systemlist { 'git', 'symbolic-ref', '--quiet', 'refs/remotes/origin/HEAD' }
  if vim.v.shell_error == 0 and sym[1] and sym[1] ~= '' then return (sym[1]:gsub('^refs/remotes/', '')) end

  local candidates = { 'origin/main', 'origin/master', 'origin/develop', 'main', 'master', 'develop' }
  for _, candidate in ipairs(candidates) do
    vim.fn.system { 'git', 'rev-parse', '--verify', '--quiet', candidate }
    if vim.v.shell_error == 0 then return candidate end
  end
  return nil
end

diffview.setup {
  diff_binaries = false,
  enhanced_diff_hl = true, -- Intra-line word diff highlighting (Azure DevOps style)
  use_icons = vim.g.have_nerd_font,

  view = {
    default = {
      layout = 'diff2_horizontal',
      winbar_info = false,
    },
    merge_tool = {
      layout = 'diff3_mixed',
      disable_diagnostics = true,
      winbar_info = true,
    },
    file_history = {
      layout = 'diff2_horizontal',
      winbar_info = false,
    },
  },

  file_panel = {
    listing_style = 'tree',
    tree_options = {
      flatten_dirs = true,
      folder_statuses = 'only_folded',
    },
    win_config = {
      position = 'left',
      width = 35,
    },
  },

  hooks = {
    diff_buf_win_enter = function(_, winid, _)
      -- Always keep the signcolumn visible next to line numbers for the signs
      -- painted by custom/diffview-signs.lua.
      vim.wo[winid].signcolumn = 'yes'
      vim.wo[winid].wrap = false
      -- Global config has list=true (trail=·, tab=»). In a diff that is noise.
      vim.wo[winid].list = false
    end,
  },

  keymaps = {
    view = {
      -- Diffview defaults would steal dap breakpoint and Dotnet keymaps.
      { 'n', '<leader>b', false },
      { 'n', '<leader>co', false },
      { 'n', '<leader>ct', false },
      { 'n', '<leader>cb', false },
      { 'n', '<leader>ca', false },
      { 'n', '<leader>cO', false },
      { 'n', '<leader>cT', false },
      { 'n', '<leader>cB', false },
      { 'n', '<leader>cA', false },
      { 'n', 'q', '<cmd>DiffviewClose<CR>', { desc = 'Close Diffview' } },
    },
    file_panel = {
      { 'n', '<leader>b', false },
      { 'n', '<leader>cO', false },
      { 'n', '<leader>cT', false },
      { 'n', '<leader>cB', false },
      { 'n', '<leader>cA', false },
      { 'n', 'q', '<cmd>DiffviewClose<CR>', { desc = 'Close Diffview' } },
    },
    file_history_panel = {
      { 'n', 'q', '<cmd>DiffviewClose<CR>', { desc = 'Close Diffview' } },
    },
  },
}

---Opens a Telescope branch picker and passes the selected branch name to `on_select`.
---@param prompt_title string
---@param on_select fun(branch: string)
local function pick_branch(prompt_title, on_select)
  local builtin = require 'telescope.builtin'
  local actions = require 'telescope.actions'
  local action_state = require 'telescope.actions.state'

  builtin.git_branches {
    prompt_title = prompt_title,
    attach_mappings = function(prompt_bufnr)
      actions.select_default:replace(function()
        local selection = action_state.get_selected_entry()
        actions.close(prompt_bufnr)
        if not selection or not selection.value then return end
        local branch = vim.trim(selection.value)
        vim.schedule(function() on_select(branch) end)
      end)
      return true
    end,
  }
end

---Opens a Telescope commit picker and passes the selected commit hash to `on_select`.
---@param prompt_title string
---@param on_select fun(commit: string)
local function pick_commit(prompt_title, on_select)
  local builtin = require 'telescope.builtin'
  local actions = require 'telescope.actions'
  local action_state = require 'telescope.actions.state'

  builtin.git_commits {
    prompt_title = prompt_title,
    attach_mappings = function(prompt_bufnr)
      actions.select_default:replace(function()
        local selection = action_state.get_selected_entry()
        actions.close(prompt_bufnr)
        if not selection or not selection.value then return end
        local commit = vim.trim(selection.value)
        vim.schedule(function() on_select(commit) end)
      end)
      return true
    end,
  }
end

---Opens a PR-style diff of current branch + working tree changes against `target_branch`.
---Uses the merge base and `--imply-local` so uncommitted work shows up in the
---same comparison, which is what "review my PR" means.
---@param target_branch string
local function open_pr_diff_against(target_branch) vim.cmd(('DiffviewOpen %s...HEAD --imply-local'):format(target_branch)) end

local map = function(mode, keys, rhs, desc) vim.keymap.set(mode, keys, rhs, { desc = desc, silent = true }) end

-- <leader>gd: Toggle working tree (staged + unstaged) vs HEAD
map('n', '<leader>gd', function()
  if diffview_lib.get_current_view() then
    vim.cmd 'DiffviewClose'
  else
    vim.cmd 'DiffviewOpen'
  end
end, '[G]it [D]iff working tree vs HEAD (Toggle)')

-- <leader>gp: Quick PR view against auto-detected default branch (origin/main, main, master)
map('n', '<leader>gp', function()
  local default_branch = get_default_branch()
  if not default_branch then
    vim.notify('Could not auto-detect default branch; select target branch manually', vim.log.levels.WARN)
    pick_branch('Diffview PR: Selecciona rama DESTINO', open_pr_diff_against)
    return
  end
  open_pr_diff_against(default_branch)
end, '[G]it [P]R view vs default branch (main/master)')

-- <leader>gm: 1-step PR view (current work vs chosen target branch)
map(
  'n',
  '<leader>gm',
  function() pick_branch('Diffview PR: Selecciona rama DESTINO (contra tu trabajo actual)', open_pr_diff_against) end,
  '[G]it diff vs target branch ([M]erge-base PR view)'
)

-- <leader>gM: 2-step branch comparison (choose target/base branch, then source/changes branch)
map('n', '<leader>gM', function()
  pick_branch('1/2 Diffview: Selecciona rama DESTINO / BASE (ej. main)', function(base_branch)
    pick_branch(
      ('2/2 Diffview: Selecciona rama ORIGEN / CAMBIOS (contra %s)'):format(base_branch),
      function(head_branch) vim.cmd(('DiffviewOpen %s...%s'):format(base_branch, head_branch)) end
    )
  end)
end, '[G]it diff [M]erge-base between two chosen branches')

-- <leader>gc: 1-step commit comparison (current work vs chosen commit)
map('n', '<leader>gc', function()
  pick_commit('Diffview: Selecciona COMMIT contra tu trabajo actual', function(commit) vim.cmd('DiffviewOpen ' .. commit) end)
end, '[G]it diff working tree vs [C]ommit')

-- <leader>gC: 2-step commit comparison (choose base commit, then target commit)
map('n', '<leader>gC', function()
  pick_commit('1/2 Diffview: Selecciona COMMIT BASE (inicial)', function(base_commit)
    local short_base = base_commit:sub(1, 7)
    pick_commit(('2/2 Diffview: Selecciona COMMIT DESTINO (contra %s)'):format(short_base), function(target_commit)
      -- `base^..target` includes the base commit's own changes, which is what
      -- "review the commits from A to B" means. A root commit has no parent,
      -- so fall back to `base..target` there.
      local parent = vim.trim(vim.fn.system { 'git', 'rev-parse', '--verify', '--quiet', base_commit .. '^' })
      local range = (vim.v.shell_error == 0 and parent ~= '') and (parent .. '..' .. target_commit) or (base_commit .. '..' .. target_commit)
      vim.cmd('DiffviewOpen ' .. range)
    end)
  end)
end, '[G]it diff between two [C]ommits (base included)')

-- <leader>gf: File history (normal mode = full file, visual mode = selected lines `-L`)
map('n', '<leader>gf', '<cmd>DiffviewFileHistory %<CR>', '[G]it [F]ile history (current file)')
map('v', '<leader>gf', ':DiffviewFileHistory<CR>', '[G]it [F]ile history (selected lines)')

-- <leader>gh: Branch / repository commit history
map('n', '<leader>gh', '<cmd>DiffviewFileHistory<CR>', '[G]it branch [H]istory')

-- <leader>ge: Toggle file tree panel in Diffview
map('n', '<leader>ge', '<cmd>DiffviewToggleFiles<CR>', '[G]it Diffview toggle file [E]xplorer')

-- <leader>gq: Close Diffview
map('n', '<leader>gq', '<cmd>DiffviewClose<CR>', '[G]it Diffview [Q]uit')

-- Gutter signs (+ ~ _ ‾) computed from the two panes on screen.
local dvsigns = require 'custom.diffview-signs'

local dvsigns_group = vim.api.nvim_create_augroup('custom-diffview-signs', { clear = true })

-- Fires each time a file is shown in the panes.
vim.api.nvim_create_autocmd('User', {
  group = dvsigns_group,
  pattern = 'DiffviewDiffBufWinEnter',
  callback = function() vim.schedule(dvsigns.refresh) end,
})

-- Repaint after the layout is rebuilt (layout cycle, refresh, resize).
vim.api.nvim_create_autocmd('User', {
  group = dvsigns_group,
  pattern = { 'DiffviewViewPostLayout', 'DiffviewViewEnter' },
  callback = function() vim.schedule(dvsigns.refresh) end,
})

-- Buffers persist after the view is gone; drop the marks so they cannot leak
-- into the normal editing of those files.
vim.api.nvim_create_autocmd('User', {
  group = dvsigns_group,
  pattern = 'DiffviewViewClosed',
  callback = dvsigns.clear_all,
})
