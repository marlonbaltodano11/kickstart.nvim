-- Open the file / directory / URL under the cursor with the OS default app.
--
-- Why not just the built-in `gx`: Neovim 0.12 maps `gx` to a handler in
-- vim._core.defaults that calls vim.ui.open() and then BLOCKS for 1000 ms
-- (cmd:wait(1000)). On Windows the launcher is
--   { "cmd.exe", "/c", "start", "", <path> }
-- and `start` only returns once the shell association handler is spawned,
-- which on Windows can take over a second and make `gx` print
-- "vim.ui.open: command timeout (124)" even though the app did open. Worse,
-- `cmd /c start` with a NONEXISTENT path blocks on the
-- "How do you want to open this file?" dialog, which is what happened when
-- <cfile> picked up binary garbage from a PNG buffer ("<89>PNG", "󰸭", ...).
--
-- This module instead:
--   1. resolves the target (buffer-relative first, then cwd) and only opens
--      things that actually exist, or real URIs -- so junk never reaches the shell;
--   2. asks neo-tree / mini.files for the node path under the cursor instead of
--      expanding <cfile>, which in those buffers captures the NerdFont icon, the
--      truncated filename or the git status glyph ("󰌝", "review-...-fe");
--   3. launches with `rundll32 url.dll,FileProtocolHandler` (~40 ms, same shell
--      association lookup) and never waits for it.

local M = {}

local is_win = vim.fn.has 'win32' == 1

--- @param target string
--- @return boolean
local function is_uri(target)
  -- Require at least 2 chars in the scheme: a single letter is a Windows drive.
  return target:match '^%a[%w+.-]+:' ~= nil
end

--- Tree buffers (neo-tree, mini.files) show a decoration around the real name.
--- @return boolean
local function is_tree_buffer()
  local ft = vim.bo.filetype
  return ft == 'neo-tree' or ft == 'minifiles'
end

--- Path of the node / entry under the cursor in a tree buffer.
--- @return string|nil target
local function tree_target()
  if vim.bo.filetype == 'neo-tree' then
    local ok, state = pcall(function() return require('neo-tree.sources.manager').get_state_for_window() end)
    if not ok or type(state) ~= 'table' or not state.tree then return nil end

    local node_ok, node = pcall(state.tree.get_node, state.tree)
    if not node_ok or type(node) ~= 'table' or node.type == 'message' then return nil end

    if node.path and node.path ~= '' then return node.path end

    -- Buffers with no path of their own (terminals) and symbol sources whose
    -- ids are not filesystem paths: prefer the backing buffer name.
    local extra = node.extra or {}
    if extra.bufnr and vim.api.nvim_buf_is_valid(extra.bufnr) then
      local name = vim.api.nvim_buf_get_name(extra.bufnr)
      if name ~= '' then return name end
    end

    local id = node:get_id()
    return (id ~= '' and id) or nil
  end

  local ok, entry = pcall(function() return require('mini.files').get_fs_entry() end)
  if ok and type(entry) == 'table' and entry.path then return entry.path end

  return nil
end

--- Candidates for the cursor position, tree buffers first.
--- @return string[]
local function cursor_candidates()
  if is_tree_buffer() then
    -- Never fall back to <cfile> here: it returns the icons/truncated text.
    local target = tree_target()
    return target and { target } or {}
  end

  local ok, urls = pcall(function() return require('vim.ui')._get_urls() end)
  return (ok and urls) or { vim.fn.expand '<cfile>' }
end

--- @param target string
--- @return boolean ok
--- @return string|nil err
local function launch(target)
  if is_win then
    -- rundll32 wants native separators; vim.fs.normalize() gives forward ones.
    local arg = is_uri(target) and target or (target:gsub('/', '\\'))
    local ok, res = pcall(vim.system, { 'rundll32', 'url.dll,FileProtocolHandler', arg }, { detach = true }, function(out)
      if out.code ~= 0 then vim.schedule(function() vim.notify(('gx: launcher exited with %d for %s'):format(out.code, target), vim.log.levels.WARN) end) end
    end)
    return ok, (not ok) and tostring(res) or nil
  end

  local obj, err = vim.ui.open(target)
  return obj ~= nil, err
end

--- Resolve a <cfile>-style string to an existing path or a URI.
--- @param raw string
--- @return string|nil target
--- @return string|nil err
local function resolve(raw)
  local target = vim.trim(raw)
  if target == '' then return nil, nil end
  if is_uri(target) then return target, nil end

  local candidates = {}
  local absolute = target:match '^%a:[/\\]' or vim.startswith(target, '/') or vim.startswith(target, '\\')
  if absolute then
    candidates[1] = target
  else
    -- Markdown notes usually link relative to the file they live in.
    local buf = vim.api.nvim_buf_get_name(0)
    if buf ~= '' and not is_uri(buf) then candidates[#candidates + 1] = vim.fs.joinpath(vim.fs.dirname(buf), target) end
    candidates[#candidates + 1] = target
  end

  for _, candidate in ipairs(candidates) do
    local path = vim.fs.normalize(candidate)
    if vim.uv.fs_stat(path) then
      -- Absolute: the launcher is detached, so its cwd is not guaranteed.
      return vim.fs.normalize(vim.fn.fnamemodify(candidate, ':p')), nil
    end
  end

  return nil, ('gx: no file or URL under cursor (%s)'):format(target)
end

--- Open `raw`, or whatever `gx` would have picked up at the cursor.
--- @param raw? string
function M.open(raw)
  local candidates
  if raw then
    candidates = { raw }
  else
    candidates = cursor_candidates()
  end

  local opened = false
  local last_err
  for _, candidate in ipairs(candidates) do
    local target, err = resolve(candidate)
    if target then
      local ok, lerr = launch(target)
      if not ok then vim.notify(lerr or ('gx: could not launch %s'):format(target), vim.log.levels.ERROR) end
      opened = true
    elseif err then
      last_err = err
    end
  end

  if not opened then vim.notify(last_err or 'gx: no file or URL under cursor', vim.log.levels.WARN) end
end

--- Same as M.open() for a visual selection (mixes multi-line URLs back together).
function M.open_selection()
  local lines = vim.fn.getregion(vim.fn.getpos '.', vim.fn.getpos 'v', { type = vim.fn.mode() })
  M.open(table.concat(vim.iter(lines):map(vim.trim):totable()))
end

--- Open the current buffer's file with the OS default app. Inside a tree buffer
--- (neo-tree, mini.files) this opens the node under the cursor, like `gx`.
function M.open_current()
  if is_tree_buffer() then
    M.open()
    return
  end

  local name = vim.api.nvim_buf_get_name(0)
  if name == '' or is_uri(name) then
    vim.notify('gX: current buffer is not a file on disk', vim.log.levels.WARN)
    return
  end

  local path = vim.fs.normalize(name)
  if not vim.uv.fs_stat(path) then
    vim.notify(('gX: file does not exist on disk (%s)'):format(path), vim.log.levels.WARN)
    return
  end

  M.open(path)
end

--- Exposed for tests.
M._resolve = resolve
M._tree_target = tree_target

return M
