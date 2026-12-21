-- Run from the config root: nvim --headless --clean -l tests/macrobank_spec.lua
local config_dir = vim.fs.dirname(vim.fs.dirname(vim.fs.normalize(debug.getinfo(1, 'S').source:sub(2))))
local pack_dir = vim.fs.joinpath(vim.fn.stdpath 'data', 'site', 'pack', 'core', 'opt')
vim.opt.rtp:prepend(config_dir)
vim.opt.rtp:append(vim.fs.joinpath(pack_dir, 'macrobank.nvim'))

-- macrobank's default store lives in stdpath('config'); isolate both so a
-- failing run cannot drop files into the real config or data directories.
local tmp = vim.fs.normalize(vim.fn.tempname())
vim.env.XDG_DATA_HOME = vim.fs.joinpath(tmp, 'data')
vim.env.XDG_CONFIG_HOME = vim.fs.joinpath(tmp, 'config')
assert(vim.startswith(vim.fs.normalize(vim.fn.stdpath 'data'), tmp), 'stdpath data is not isolated')
assert(vim.startswith(vim.fs.normalize(vim.fn.stdpath 'config'), tmp), 'stdpath config is not isolated')

require('custom.macrobank').setup()
local Store = require 'macrobank.store'
local S = require 'macrobank.scopes'

local failures = 0
local function test(name, fn)
  local ok, err = pcall(fn)
  print((ok and 'PASS ' or 'FAIL ') .. name .. (ok and '' or ('\n     ' .. tostring(err))))
  if not ok then failures = failures + 1 end
end

local function eq(expected, actual, what)
  if not vim.deep_equal(expected, actual) then error(string.format('%s: expected %s, got %s', what, vim.inspect(expected), vim.inspect(actual)), 2) end
end

test('saved macros go to nvim-data, not to the config repository', function()
  Store.add_many { { name = 'global', keys = 'dd', scope = { type = 'global' } } }
  assert(vim.uv.fs_stat(vim.fs.joinpath(vim.fn.stdpath 'data', 'macrobank_store.json')), 'store not written to nvim-data')
  assert(not vim.uv.fs_stat(vim.fs.joinpath(vim.fn.stdpath 'config', 'macrobank_store.json')), 'store written to the config dir')
end)

test('a cwd-scoped macro matches the directory it was saved in, and only that one', function()
  local ctx = S.current_context(function() return '' end)
  local scope = { type = 'cwd', value = S.default_value_for('cwd', ctx) }
  assert(S.matches(scope, ctx), 'does not match its own cwd')
  assert(not S.matches(scope, vim.tbl_extend('force', ctx, { cwd = tmp })), 'matches another cwd')
end)

test("letters edit text in the live editor and ' plus a letter jumps to that register", function()
  require('macrobank.editor').open()
  local mapped = vim.tbl_filter(
    function(key) return not vim.tbl_isempty(vim.fn.maparg(key, 'n', false, true)) end,
    { 'i', 'a', 'o', 'x', 'd', 'c', 'w', 'j', 'k', 'u' }
  )
  vim.api.nvim_feedkeys("'k", 'x', false)
  local row = vim.api.nvim_win_get_cursor(0)[1]
  require('macrobank.editor').close()

  eq({}, mapped, 'letters taken by the editor')
  -- Five header lines, then one line per register a-z; k is the 11th.
  eq(16, row, "row after 'k")
end)

-- Typed commands get their own undo step, fire TextChanged when Neovim waits
-- for the next key, and let scheduled callbacks run; a script does none of
-- that unless told to.
local function feed(keys)
  vim.o.undolevels = vim.o.undolevels
  local tick = vim.b.changedtick
  vim.api.nvim_feedkeys(vim.keycode(keys), 'x', false)
  if vim.b.changedtick ~= tick and vim.fn.mode() == 'n' then vim.api.nvim_exec_autocmds('TextChanged', { buffer = 0 }) end
  vim.wait(20)
end

local function label_cols_on_cursor_line()
  local row = vim.api.nvim_win_get_cursor(0)[1] - 1
  local cols = {}
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, -1, { row, 0 }, { row, -1 }, { details = true })) do
    if mark[4].virt_text_pos == 'inline' then cols[#cols + 1] = mark[3] end
  end
  return cols
end

test('text typed at the start of a live editor line lands right of the register label', function()
  vim.fn.setreg('a', 'asdf', 'c')
  require('macrobank.editor').open()
  feed "'aIX<Esc>"
  local opened = { label_cols_on_cursor_line(), vim.api.nvim_get_current_line() }
  feed 'D'
  feed 'IY<Esc>'
  local cleared = { label_cols_on_cursor_line(), vim.api.nvim_get_current_line() }
  require('macrobank.editor').close()

  eq({ { 0 }, 'Xasdf' }, opened, 'label column and text after opening')
  eq({ { 0 }, 'Y' }, cleared, 'label column and text after D re-rendered the labels')
end)

test('text typed at the start of a bank line lands right of the scope icon', function()
  require('macrobank.bank_editor').open()
  vim.fn.search '^global'
  feed 'IX<Esc>'
  local result = { label_cols_on_cursor_line(), vim.api.nvim_get_current_line():sub(1, 7) }
  require('macrobank.bank_editor').close()

  eq({ { 0 }, 'Xglobal' }, result, 'icon column and text')
end)

test('saving a live editor line twice keeps special keys intact', function()
  vim.fn.setreg('a', vim.keycode 'asdf<CR><Esc>', 'c')
  require('macrobank.editor').open()
  feed "'aIX<Esc><C-s>"
  local first = { vim.api.nvim_get_current_line(), vim.fn.getreg 'a', label_cols_on_cursor_line() }
  feed '<C-s>'
  local second = { vim.api.nvim_get_current_line(), vim.fn.getreg 'a' }
  require('macrobank.editor').close()

  eq({ 'Xasdf<CR><Esc>', vim.keycode 'Xasdf<CR><Esc>', { 0 } }, first, 'line, register and label after the first save')
  eq({ 'Xasdf<CR><Esc>', vim.keycode 'Xasdf<CR><Esc>' }, second, 'line and register after the second save')
end)

local function buffer_lines() return vim.api.nvim_buf_get_lines(0, 0, -1, false) end

test('backspace at the start of a live editor line does not join it with the previous one', function()
  vim.fn.setreg('a', 'one', 'c')
  vim.fn.setreg('b', 'two', 'c')
  require('macrobank.editor').open()
  local before = buffer_lines()
  feed "'bI<BS><BS><C-w><C-u><Esc>'aA<Del><CR><Esc>"
  local after = buffer_lines()
  require('macrobank.editor').close()

  eq(before, after, 'buffer lines')
end)

test('line edits that break the live editor layout are undone', function()
  vim.fn.setreg('a', 'one', 'c')
  vim.fn.setreg('b', 'two', 'c')
  require('macrobank.editor').open()
  local before = buffer_lines()
  local results = {}
  for _, keys in ipairs { "'bdd", "'aJ", "'aotext<Esc>", 'ggIheader<Esc>' } do
    feed(keys)
    results[keys] = vim.deep_equal(before, buffer_lines())
  end
  feed "'aIX<Esc>"
  local normal_edit = buffer_lines()[vim.api.nvim_win_get_cursor(0)[1]]
  require('macrobank.editor').close()

  eq({ ["'bdd"] = true, ["'aJ"] = true, ["'aotext<Esc>"] = true, ['ggIheader<Esc>'] = true }, results, 'layout restored after')
  eq('Xone', normal_edit, 'an edit inside one line is kept')
end)

test('a broken layout that undo cannot reach is rebuilt from the registers', function()
  vim.fn.setreg('a', 'one', 'c')
  vim.fn.setreg('b', 'two', 'c')
  require('macrobank.editor').open()
  local before = buffer_lines()
  -- Same undo step as the initial render, so undoing it would empty the buffer.
  vim.cmd "normal 'bdd"
  vim.api.nvim_exec_autocmds('TextChanged', { buffer = 0 })
  vim.wait(20)
  local after = { buffer_lines(), vim.bo.filetype }
  require('macrobank.editor').close()

  eq({ before, 'macrobank' }, after, 'lines and filetype')
end)

test('the bank undoes line edits that break its layout but keeps its own deletes', function()
  Store.add_many { { name = 'second', keys = 'yy', scope = { type = 'global' } } }
  require('macrobank.bank_editor').open()
  local before = buffer_lines()
  vim.fn.search '^global'
  feed 'dd'
  local after_dd = buffer_lines()
  vim.fn.search '^second'
  feed 'D'
  local after_delete = buffer_lines()
  feed 'u'
  local after_undo = buffer_lines()
  require('macrobank.bank_editor').close()

  eq(before, after_dd, 'lines after dd')
  eq(#before - 1, #after_delete, 'line count after D')
  eq(after_delete, after_undo, 'lines after undoing D, which the store does not undo')
end)

vim.fn.delete(tmp, 'rf')
os.exit(failures == 0 and 0 or 1)
