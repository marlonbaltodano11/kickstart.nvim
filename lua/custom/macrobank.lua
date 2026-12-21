-- Glue around macrobank.nvim. Its internals are patched below; the revision
-- they were written against is pinned in nvim-pack-lock.json.
local M = {}

-- The live editor maps every letter a-z to "jump to that register", which
-- leaves no way to enter insert mode, move with j/k, or undo. ' + letter keeps
-- the jumps without stealing the editing keys.
local function live_editor_jumps()
  local mappings = {}
  for byte = ('a'):byte(), ('z'):byte() do
    local register = string.char(byte)
    mappings['jump_' .. register] = "'" .. register
  end
  return mappings
end

local function normalize_dir(path) return (vim.fs.normalize(vim.fn.fnamemodify(path, ':p')):gsub('/$', '')) end

-- macrobank saves cwd scopes as `~/...` but compares them with the expanded
-- getcwd(), so a cwd-scoped macro never counted as active.
local function fix_cwd_scope()
  local scopes = require 'macrobank.scopes'
  if scopes.cwd_scope_fixed then return end
  scopes.cwd_scope_fixed = true

  local matches = scopes.matches
  scopes.matches = function(scope, ctx)
    if scope and scope.type == 'cwd' and scope.value then return ctx.cwd ~= '' and normalize_dir(scope.value) == normalize_dir(ctx.cwd) end
    return matches(scope, ctx)
  end
end

-- Register labels and scope icons are inline virtual text at column 0. With the
-- default right gravity, text inserted at column 0 is drawn left of them, as if
-- it had been typed into the label column.
local function pin_labels_left(buf)
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, -1, 0, -1, { details = true })) do
    local id, row, col, details = unpack(mark)
    if col == 0 and details.virt_text_pos == 'inline' and details.right_gravity then
      vim.api.nvim_buf_del_extmark(buf, details.ns_id, id)
      vim.api.nvim_buf_set_extmark(buf, details.ns_id, row, 0, {
        virt_text = details.virt_text,
        virt_text_pos = 'inline',
        priority = details.priority,
        right_gravity = false,
      })
    end
  end
end

-- Both editors map rows to registers or macros by line number, so <C-s> on a
-- shifted line would save into the wrong one. A valid buffer has exactly one
-- label per line (inline label/icon, or an overlay header on an empty line).
local function layout_is_intact(buf)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local labelled = {}
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, -1, 0, -1, { details = true })) do
    local row, position = mark[2], mark[4].virt_text_pos
    if position == 'inline' or position == 'overlay' then
      if labelled[row] or (position == 'overlay' and lines[row + 1] ~= '') then return false end
      labelled[row] = true
    end
  end
  return vim.tbl_count(labelled) == #lines
end

local function undo_seq(buf)
  return vim.api.nvim_buf_call(buf, function() return vim.fn.undotree().seq_cur end)
end

-- A break newer than the last intact state is the user's edit and is undone.
-- Otherwise undo cannot help: either the user undid one of the plugin's own
-- redraws (D in the bank), whose store change undo does not revert, or the
-- break shares an undo step with a redraw. Those rebuild the editor.
local function restore_layout(buf, reopen)
  local seq = undo_seq(buf)
  if layout_is_intact(buf) then
    vim.b[buf].macrobank_undo_seq = seq
    return
  end
  if seq > vim.b[buf].macrobank_undo_seq then vim.api.nvim_buf_call(buf, function() vim.cmd 'silent undo' end) end
  if layout_is_intact(buf) then
    vim.b[buf].macrobank_undo_seq = undo_seq(buf)
    vim.notify('MacroBank: each register and macro keeps its own line', vim.log.levels.WARN)
  else
    reopen()
    vim.notify('MacroBank: layout rebuilt, unsaved line edits were discarded', vim.log.levels.WARN)
  end
end

local function guard_line_joins(buf)
  local function at_line_start() return vim.fn.col '.' == 1 end
  local function at_line_end() return vim.fn.col '.' > #vim.api.nvim_get_current_line() end
  local guarded = {
    ['<BS>'] = at_line_start,
    ['<C-h>'] = at_line_start,
    ['<C-w>'] = at_line_start,
    ['<C-u>'] = at_line_start,
    ['<Del>'] = at_line_end,
    ['<CR>'] = function() return true end,
    ['<C-j>'] = function() return true end,
  }
  for key, blocked in pairs(guarded) do
    vim.keymap.set('i', key, function() return blocked() and '' or vim.keycode(key) end, { buffer = buf, expr = true, replace_keycodes = false })
  end
end

local function protect_layout(buf, reopen)
  pin_labels_left(buf)
  if vim.b[buf].macrobank_layout_protected then return end
  vim.b[buf].macrobank_layout_protected = true
  vim.b[buf].macrobank_undo_seq = undo_seq(buf)

  guard_line_joins(buf)
  vim.api.nvim_create_autocmd('InsertEnter', { buffer = buf, callback = function() pin_labels_left(buf) end })
  -- The editors re-create every label when they redraw, sometimes from a
  -- scheduled callback (D), so check once that callback has run.
  vim.api.nvim_create_autocmd({ 'TextChanged', 'InsertLeave' }, {
    buffer = buf,
    callback = function()
      vim.schedule(function()
        if not vim.api.nvim_buf_is_valid(buf) then return end
        pin_labels_left(buf)
        restore_layout(buf, reopen)
      end)
    end,
  })
end

-- macrobank's own <C-s> redraws the line by converting the already readable
-- text again (<CR> becomes <lt>CR>), and saving twice stores that literal text.
local function save_live_editor_line()
  -- The live editor ends with one line per register a-z, below its header.
  local first_register_row = vim.api.nvim_buf_line_count(0) - 26 + 1
  local row = vim.api.nvim_win_get_cursor(0)[1]
  if row < first_register_row then return end

  local register = string.char(('a'):byte() + row - first_register_row)
  local line = vim.api.nvim_get_current_line()
  vim.fn.setreg(register, vim.keycode(line), 'c')
  vim.api.nvim_buf_set_text(0, row - 1, 0, row - 1, #line, { vim.fn.keytrans(vim.fn.getreg(register)) })
  vim.notify('Saved @' .. register, vim.log.levels.INFO)
end

local function patch_editors()
  local editor = require 'macrobank.editor'
  local bank = require 'macrobank.bank_editor'
  if editor.labels_patched then return end
  editor.labels_patched = true

  -- The context (filetype, file, cwd) must come from the buffer the editor was
  -- opened from; rebuilding from inside the float would read the float instead.
  local function current_context()
    local store = require 'macrobank.store'
    return require('macrobank.scopes').current_context(function() return store.get_session_id() end)
  end

  local open_editor, open_bank = editor.open, bank.open
  editor.open = function(ctx)
    ctx = ctx or current_context()
    open_editor(ctx)
    protect_layout(0, function()
      editor.close()
      editor.open(ctx)
    end)
    vim.keymap.set('n', '<C-s>', save_live_editor_line, { buffer = 0, silent = true, nowait = true, desc = 'Save register' })
  end
  bank.open = function(ctx)
    ctx = ctx or current_context()
    open_bank(ctx)
    protect_layout(0, function()
      bank.close()
      bank.open(ctx)
    end)
  end

  -- These were copied from the originals when macrobank was loaded.
  local macrobank = require 'macrobank'
  macrobank.open_live, macrobank.open_bank = editor.open, bank.open
end

function M.setup()
  require('macrobank').setup {
    -- The default, stdpath('config'), is this git repository.
    store_path_global = vim.fs.joinpath(vim.fn.stdpath 'data', 'macrobank_store.json'),
    nerd_icons = vim.g.have_nerd_font == true,
    live_editor_mappings = vim.tbl_extend('force', live_editor_jumps(), { save = false }),
  }
  fix_cwd_scope()
  patch_editors()
end

return M
