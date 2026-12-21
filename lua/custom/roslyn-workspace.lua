--- Roslyn workspace resolution + git change watcher for easy-dotnet.
---
--- Why this module exists:
---   `easy-dotnet.nvim` caches ONE solution per Neovim `cwd`
---   (`easy-dotnet.current_solution`) and `find_project_or_solution` returns that
---   cached solution for *every* buffer under `cwd`. When Neovim is started in a
---   parent folder that contains several repositories, files from repository B
---   attach to repository A's Roslyn workspace (they land in "Miscellaneous
---   Files", so `gd` / `gri` stop resolving).
---
---   On top of that, easy-dotnet's own `git_branch_watcher` only watches
---   `.git/HEAD`, so `git pull` (same branch, new commit) never refreshes the
---   workspace and Roslyn keeps serving stale source.
---
--- What this module does:
---   1. Resolves the Roslyn `root_dir` from the buffer's own `.csproj`, never
---      from a single global `cwd` cache. The search is bounded by that
---      project's git repository, so sibling repositories can never win.
---   2. Watches `.git/HEAD` + the active branch ref + `packed-refs` and restarts
---      only the `easy_dotnet` clients that belong to the changed repository,
---      after a `git pull`, `merge`, `rebase`, `reset` or branch switch.
---
--- All paths handed back to easy-dotnet are `vim.fs.normalize`d (forward
--- slashes on Windows) because easy-dotnet compares roots with exactly that
--- representation (`vim.lsp.get_clients { root_dir = ... }` is a plain string
--- comparison).
local M = {}

local paths = require 'custom.dotnet-paths'

local SLN_PATTERNS = paths.SLN_PATTERNS
local norm = paths.canonical
local list_dir_matches = paths.list_dir_matches
local find_repo_root = paths.find_repo_root

local DEBOUNCE_MS = 600
local RESTART_DELAY_MS = 250

---@class RoslynWorkspace.GitState
---@field git_dir string
---@field head_path string
---@field ref_path string|nil
---@field packed_refs_path string|nil
---@field fingerprint string

---@type table<string, { watchers: uv.uv_fs_event_t[], timer: uv.uv_timer_t|nil, fingerprint: string, paths: string[] }>
local watchers = {}
---@type table<integer, string> client id -> root_dir
local client_roots = {}
--- Solutions picked in repositories with several of them. easy-dotnet only
--- persists the choice when cwd is inside that repository, so without this the
--- picker would reappear for every buffer opened from a parent folder.
---@type table<string, string> repo root -> solution path
local chosen_solutions = {}

-- ---------------------------------------------------------------------------
-- Path helpers
-- ---------------------------------------------------------------------------

---@param path string
---@param root string
---@return boolean
local function within(path, root)
  if not path or not root then return false end
  local p = norm(path)
  local r = norm(root)
  if r:sub(-1) == '/' then r = r:sub(1, -2) end
  return p == r or vim.startswith(p, r .. '/')
end

--- A project file above the git root belongs to another tree (e.g. a stray
--- `.csproj` in a parent folder), so the upward search stops at the repository.
---@param dir string
---@return string|nil project Absolute path of the nearest project file
local function nearest_project(dir)
  local repo_root = find_repo_root(dir)
  local stop = repo_root and vim.fs.dirname(repo_root) or paths.home_dir()
  local found = vim.fs.find(
    function(name) return name:match '%.csproj$' ~= nil or name:match '%.fsproj$' ~= nil end,
    { path = dir, upward = true, type = 'file', limit = 1, stop = stop }
  )
  if not found or not found[1] then return nil end
  return norm(found[1])
end

-- ---------------------------------------------------------------------------
-- Public: is this directory a .NET workspace?
-- ---------------------------------------------------------------------------

M.is_dotnet_cwd = paths.is_dotnet_workspace

-- ---------------------------------------------------------------------------
-- Public: root_dir resolution for easy-dotnet's Roslyn client
-- ---------------------------------------------------------------------------

--- Cached solution is only trusted when it lives inside the same repository as
--- the buffer being opened.
---@param cached string|nil
---@param repo_root string|nil
---@return string|nil
local function trusted_cached_solution(cached, repo_root)
  if not cached or cached == '' then return nil end
  if vim.fn.filereadable(cached) ~= 1 then return nil end
  if not repo_root then return nil end
  if not within(cached, repo_root) then return nil end
  return cached
end

---@param repo_root string
---@param proj_dir string
---@return string[] solutions Solutions between `proj_dir` and `repo_root` (inclusive)
local function collect_solutions(proj_dir, repo_root)
  local solutions = {}
  local current = norm(proj_dir)
  while current do
    vim.list_extend(solutions, list_dir_matches(current, SLN_PATTERNS))
    if norm(current) == norm(repo_root) then break end
    local parent = vim.fs.dirname(current)
    if not parent or norm(parent) == norm(current) then break end
    current = parent
  end
  return solutions
end

--- Drop duplicates, keep deterministic order.
---@param solutions string[]
---@return string[]
local function dedupe(solutions)
  local seen = {}
  local out = {}
  for _, solution in ipairs(solutions) do
    local key = norm(solution)
    if not seen[key] then
      seen[key] = true
      out[#out + 1] = key
    end
  end
  return out
end

--- Resolve the Roslyn workspace root for a buffer.
--- Signature matches easy-dotnet's `find_project_or_solution(bufnr, cb)`.
---@param bufnr integer
---@param cb fun(root_dir: string|nil)
function M.resolve_root_dir(bufnr, cb)
  local buf_path = vim.api.nvim_buf_get_name(bufnr)
  if buf_path == '' or buf_path:match '^%a+://' then
    cb(nil)
    return
  end
  buf_path = norm(buf_path)
  if vim.fn.filereadable(buf_path) ~= 1 then
    cb(nil)
    return
  end

  local project = nearest_project(vim.fs.dirname(buf_path))
  if not project then
    -- Not part of any project: Roslyn will mark it as miscellaneous, which is
    -- the correct outcome. Bounding it to the file's directory avoids attaching
    -- the buffer to an unrelated repository workspace.
    cb(norm(vim.fs.dirname(buf_path)))
    return
  end
  project = norm(project)
  local proj_dir = norm(vim.fs.dirname(project))

  local repo_root = find_repo_root(proj_dir)
  if not repo_root then repo_root = proj_dir end
  repo_root = norm(repo_root)

  local solutions = dedupe(collect_solutions(proj_dir, repo_root))

  if #solutions == 0 then
    cb(proj_dir)
    return
  end

  local current_solution = require 'easy-dotnet.current_solution'
  local cwd_inside_repo = within(vim.fn.getcwd(), repo_root)

  if #solutions == 1 then
    if cwd_inside_repo then pcall(current_solution.set_solution, solutions[1]) end
    cb(norm(vim.fs.dirname(solutions[1])))
    return
  end

  -- Several solutions in the same repository: prefer the persisted choice only
  -- when it belongs to *this* repository.
  local cached = trusted_cached_solution(chosen_solutions[repo_root], repo_root)
  if not cached then
    local ok = pcall(function() cached = current_solution.try_get_selected_solution() end)
    cached = ok and trusted_cached_solution(cached, repo_root) or nil
  end
  if cached then
    for _, solution in ipairs(solutions) do
      if norm(solution) == norm(cached) then
        cb(norm(vim.fs.dirname(solution)))
        return
      end
    end
  end

  local options = {}
  for _, solution in ipairs(solutions) do
    options[#options + 1] = { display = solution }
  end

  local answered = false
  ---@param root string
  local function answer(root)
    if answered then return end
    answered = true
    cb(root)
  end

  local ok, err = pcall(function()
    require('easy-dotnet.picker').picker(nil, options, function(selected)
      if not selected or not selected.display then
        answer(proj_dir)
        return
      end
      local chosen = norm(selected.display)
      local chosen_root = norm(vim.fs.dirname(chosen))
      chosen_solutions[repo_root] = chosen
      answer(chosen_root)
      if cwd_inside_repo and #vim.lsp.get_clients { name = 'easy_dotnet', root_dir = chosen_root } == 0 then pcall(current_solution.set_solution, chosen) end
    end, 'Pick solution file to start Roslyn from', true, true)
  end)
  if not ok then
    -- Without an answer the buffer would never get an LSP client.
    vim.notify('[Roslyn] solution picker failed; using the project directory: ' .. tostring(err), vim.log.levels.WARN)
    answer(proj_dir)
  end
end

-- ---------------------------------------------------------------------------
-- Git state (HEAD + active ref + packed-refs)
-- ---------------------------------------------------------------------------

---@param path string
---@return string|nil
local function read_file(path)
  if not path then return nil end
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok or type(lines) ~= 'table' then return nil end
  return (table.concat(lines, '\n'):gsub('%s+$', ''))
end

--- `.git` may be a file (worktrees, submodules) containing `gitdir: <path>`.
---@param repo_root string
---@param git_entry string
---@return string|nil
local function resolve_git_dir(repo_root, git_entry)
  local stat = vim.uv.fs_stat(git_entry)
  if not stat then return nil end
  if stat.type == 'directory' then return norm(git_entry) end

  local contents = read_file(git_entry)
  local gitdir = contents and contents:match '^gitdir:%s*(.-)%s*$'
  if not gitdir or gitdir == '' then return nil end
  if gitdir:match '^%a:[/\\]' or gitdir:match '^[/\\]' then return norm(gitdir) end
  return norm(vim.fs.joinpath(repo_root, gitdir))
end

---@param git_dir string
---@param ref string
---@return string|nil sha
local function sha_from_packed_refs(git_dir, ref)
  local contents = read_file(vim.fs.joinpath(git_dir, 'packed-refs'))
  if not contents then return nil end
  for line in contents:gmatch '[^\r\n]+' do
    if line:sub(1, 1) ~= '#' and line:sub(1, 1) ~= '^' then
      local sha, name = line:match '^(%x+)%s+(.+)$'
      if name and vim.trim(name) == ref then return sha end
    end
  end
  return nil
end

---@param root_dir string
---@return RoslynWorkspace.GitState|nil
function M.read_git_state(root_dir)
  local repo_root, git_entry = find_repo_root(root_dir)
  if not repo_root or not git_entry then return nil end
  local git_dir = resolve_git_dir(repo_root, git_entry)
  if not git_dir then return nil end

  local head_path = vim.fs.joinpath(git_dir, 'HEAD')
  local head = read_file(head_path)
  if not head then return nil end

  local ref = head:match '^ref:%s*(.-)%s*$'
  local ref_path, ref_sha
  if ref then
    ref_path = vim.fs.joinpath(git_dir, ref)
    ref_sha = read_file(ref_path)
    if not ref_sha then ref_sha = sha_from_packed_refs(git_dir, ref) end
  end

  local packed_refs_path = vim.fs.joinpath(git_dir, 'packed-refs')
  if vim.fn.filereadable(packed_refs_path) ~= 1 then packed_refs_path = nil end
  if ref_path and vim.fn.filereadable(ref_path) ~= 1 then ref_path = nil end

  return {
    git_dir = git_dir,
    head_path = head_path,
    ref_path = ref_path,
    packed_refs_path = packed_refs_path,
    fingerprint = head .. '|' .. (ref_sha or ''),
  }
end

-- ---------------------------------------------------------------------------
-- Git watcher: restart Roslyn when the repository moves under our feet
-- ---------------------------------------------------------------------------

---@param root_dir string
local function close_watchers(root_dir)
  local state = watchers[root_dir]
  if not state then return end
  watchers[root_dir] = nil
  if state.timer then pcall(function()
    state.timer:stop()
    state.timer:close()
  end) end
  for _, watcher in ipairs(state.watchers or {}) do
    pcall(function()
      watcher:stop()
      watcher:close()
    end)
  end
end

--- Re-fire `FileType` on every C#/Razor buffer under `root_dir` so
--- `vim.lsp.enable('easy_dotnet')` boots a fresh client for the new git state.
--- Mirrors easy-dotnet's own `restart_root` helper.
---@param root_dir string
local function restart_buffers(root_dir)
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(bufnr) then
      local ft = vim.bo[bufnr].filetype
      local name = vim.api.nvim_buf_get_name(bufnr)
      if (ft == 'cs' or ft == 'razor') and vim.bo[bufnr].buftype == '' and within(name, root_dir) then
        vim.schedule(function()
          if vim.api.nvim_buf_is_valid(bufnr) then
            -- Run inside the buffer: `FileType` handlers (and the Roslyn
            -- `on_attach` they trigger) expect the target buffer to be current.
            vim.api.nvim_buf_call(bufnr, function() pcall(vim.api.nvim_exec_autocmds, 'FileType', { buffer = bufnr }) end)
          end
        end)
      end
    end
  end
end

---@param root_dir string
---@param reason string
local function restart_roslyn(root_dir, reason)
  local clients = vim.tbl_filter(
    function(client) return client.name == 'easy_dotnet' and client.root_dir and norm(client.root_dir) == norm(root_dir) end,
    vim.lsp.get_clients { name = 'easy_dotnet' }
  )

  if #clients == 0 then return end

  vim.notify(string.format('[Roslyn] %s in %s; restarting easy_dotnet.', reason, vim.fs.basename(root_dir)), vim.log.levels.INFO)
  pcall(vim.cmd, 'checktime')

  for _, client in ipairs(clients) do
    pcall(function() client:stop(true) end)
  end

  vim.defer_fn(function() restart_buffers(root_dir) end, RESTART_DELAY_MS)
end

---@param root_dir string
---@param state table
local function schedule_check(root_dir, state)
  if not state.timer then return end
  state.timer:stop()
  state.timer:start(
    DEBOUNCE_MS,
    0,
    vim.schedule_wrap(function()
      local entry = watchers[root_dir]
      if not entry then return end
      local current = M.read_git_state(root_dir)
      if not current then return end
      if current.fingerprint == entry.fingerprint then return end
      entry.fingerprint = current.fingerprint
      restart_roslyn(root_dir, 'Git history changed')
    end)
  )
end

---@param state table
---@param path string|nil
local function add_watcher(state, path)
  if not path or vim.uv.fs_stat(path) == nil then return end
  local watcher = vim.uv.new_fs_event()
  if not watcher then return end
  -- `uv.fs_event:start` returns a handle plus an error instead of throwing on
  -- luv-level failures, so the pcall result alone is not enough: a watcher that
  -- never started would sit in `state.watchers` and be "closed" on every
  -- teardown without ever firing.
  local ok, started = pcall(function()
    return watcher:start(path, {}, function()
      if state.on_event then state.on_event() end
    end)
  end)
  if ok and started then
    state.watchers[#state.watchers + 1] = watcher
  else
    pcall(function() watcher:close() end)
  end
end

---@param root_dir string
function M.attach_git_watcher(root_dir)
  root_dir = norm(root_dir)
  if watchers[root_dir] then return end

  local git_state = M.read_git_state(root_dir)
  if not git_state or not git_state.fingerprint then return end

  -- `state` must exist as a local BEFORE the table constructor: a `local x =
  -- { ... function() ... x ... end }` closure resolves `x` to the enclosing
  -- scope (`_G.state`, i.e. nil), not to the local being defined, so `on_event`
  -- would call `schedule_check(root_dir, nil)` forever.
  local state
  state = {
    watchers = {},
    timer = vim.uv.new_timer(),
    fingerprint = git_state.fingerprint,
    on_event = function() schedule_check(root_dir, state) end,
  }
  if not state.timer then return end

  -- `.git` directory: HEAD and packed-refs are direct children, and on Windows
  -- libuv watches it recursively, which also covers refs/heads and logs.
  add_watcher(state, git_state.git_dir)
  -- Active branch ref (may be missing on packed-refs-only clones).
  add_watcher(state, git_state.ref_path)
  add_watcher(state, git_state.packed_refs_path)

  if #state.watchers == 0 then
    pcall(function() state.timer:close() end)
    return
  end

  watchers[root_dir] = state
end

--- Safety net for platforms where an atomic ref rename is not reported.
function M.check_all()
  for root_dir, state in pairs(watchers) do
    local current = M.read_git_state(root_dir)
    if current and current.fingerprint ~= state.fingerprint then
      state.fingerprint = current.fingerprint
      restart_roslyn(root_dir, 'Git history changed')
    end
  end
end

-- ---------------------------------------------------------------------------
-- Setup
-- ---------------------------------------------------------------------------

function M.setup()
  -- Both overrides are required: without them every buffer under a multi-repo
  -- cwd silently attaches to the first repository's workspace.
  local ok, lsp = pcall(require, 'easy-dotnet.roslyn.lsp')
  if ok and lsp then
    lsp.find_project_or_solution = M.resolve_root_dir
  else
    vim.notify('[Roslyn] easy-dotnet.roslyn.lsp not found; per-repository root_dir is disabled', vim.log.levels.WARN)
  end

  -- easy-dotnet assigned its own resolver inside `dotnet.setup {}`; override it
  -- now that we are loaded (vim.lsp.config merges, it does not replace).
  local ok_config, err = pcall(vim.lsp.config, 'easy_dotnet', { root_dir = M.resolve_root_dir })
  if not ok_config then vim.notify('[Roslyn] could not override easy_dotnet root_dir: ' .. tostring(err), vim.log.levels.WARN) end

  local group = vim.api.nvim_create_augroup('custom-roslyn-workspace', { clear = true })

  vim.api.nvim_create_autocmd('LspAttach', {
    group = group,
    callback = function(args)
      local client = vim.lsp.get_client_by_id(args.data.client_id)
      if not client or client.name ~= 'easy_dotnet' or not client.root_dir then return end
      client_roots[client.id] = norm(client.root_dir)
      M.attach_git_watcher(client.root_dir)
    end,
  })

  vim.api.nvim_create_autocmd('LspDetach', {
    group = group,
    callback = function(args)
      local detached_id = args.data.client_id
      local root_dir = client_roots[detached_id]
      if not root_dir then return end
      vim.schedule(function()
        -- `LspDetach` fires per *buffer*, not per client exit: closing one C#
        -- buffer of a workspace must not tear the git watcher down while other
        -- buffers still hold the same client. Only the client going away (and
        -- leaving no attached buffer behind) actually ends the workspace.
        local detached_still_active = false
        local still_alive = false
        for _, client in ipairs(vim.lsp.get_clients { name = 'easy_dotnet' }) do
          if not client:is_stopped() and client.root_dir and norm(client.root_dir) == root_dir then
            client_roots[client.id] = root_dir
            if next(client.attached_buffers or {}) ~= nil then
              still_alive = true
              if client.id == detached_id then detached_still_active = true end
            end
          end
        end
        if not detached_still_active then client_roots[detached_id] = nil end
        if not still_alive then close_watchers(root_dir) end
      end)
    end,
  })

  -- Fallback checks: Windows does not always report atomic ref renames, and a
  -- `git pull` executed inside Neovim's own terminal does not touch our watchers
  -- on every filesystem.
  local function check_time()
    pcall(vim.cmd, 'checktime')
    M.check_all()
  end

  vim.api.nvim_create_autocmd({ 'FocusGained', 'TermClose' }, {
    group = group,
    callback = function() vim.schedule(check_time) end,
  })

  vim.api.nvim_create_autocmd('User', {
    group = group,
    pattern = 'FugitiveChanged',
    callback = function() vim.schedule(check_time) end,
  })

  vim.api.nvim_create_autocmd('VimLeavePre', {
    group = group,
    callback = function()
      for root_dir in pairs(watchers) do
        close_watchers(root_dir)
      end
    end,
  })
end

return M
