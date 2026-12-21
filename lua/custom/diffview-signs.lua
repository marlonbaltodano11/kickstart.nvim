-- Gutter signs (+ ~ _ ‾) inside diffview panes.
--
-- gitsigns cannot do this correctly. It always diffs a buffer against one base
-- revision, so inside `:DiffviewOpen HEAD~1` the left pane has no base at all,
-- and pointing gitsigns at HEAD~1 via `gitsigns.change_base()` computes wrong
-- hunks: with its default `linematch = 40` and the phantom trailing empty line
-- in `compare_text`, a pure 16-line append is reported as 22 changed lines
-- (measured against `git diff --numstat`).
--
-- Here the reference is the other pane of the diff, so the signs always match
-- exactly what the two windows are showing.
local M = {}

local ns = vim.api.nvim_create_namespace 'custom-diffview-signs'

-- Same glyphs as the gitsigns setup in init.lua, and the same highlight groups
-- so the colours already match the rest of the config.
local SIGNS = {
  add = { text = '+', hl = 'GitSignsAdd' },
  change = { text = '~', hl = 'GitSignsChange' },
  delete = { text = '_', hl = 'GitSignsDelete' },
  -- Deletion above the very first line: no line to anchor to, so mark line 1.
  topdelete = { text = '‾', hl = 'GitSignsDelete' },
}

-- Extmark sign priority. gitsigns uses 6; ours wins the cell so a stale
-- gitsigns sign can never show through in a diff pane.
local PRIORITY = 100

local tracked = {}

---@param buf integer
---@param lnum integer 1-indexed
---@param kind 'add'|'change'|'delete'|'topdelete'
local function put(buf, lnum, kind)
  local sign = SIGNS[kind]
  if not sign then return end
  if lnum < 1 or lnum > vim.api.nvim_buf_line_count(buf) then return end
  vim.api.nvim_buf_set_extmark(buf, ns, lnum - 1, 0, {
    sign_text = sign.text,
    sign_hl_group = sign.hl,
    priority = PRIORITY,
  })
end

---@param buf integer
local function clear(buf)
  if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1) end
end

---The two panes of the current diff, ordered base (left) then target (right).
---Returns nil for merge-tool layouts (3 or 4 panes), which keep their own signs.
---@return integer? base_buf, integer? target_buf
local function panes()
  local wins = {}
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.wo[win].diff then wins[#wins + 1] = win end
  end
  if #wins ~= 2 then return nil, nil end

  table.sort(wins, function(x, y)
    local xrow, xcol = unpack(vim.api.nvim_win_get_position(x))
    local yrow, ycol = unpack(vim.api.nvim_win_get_position(y))
    if xrow ~= yrow then return xrow < yrow end
    return xcol < ycol
  end)

  return vim.api.nvim_win_get_buf(wins[1]), vim.api.nvim_win_get_buf(wins[2])
end

---Read a pane's lines, treating diffview's placeholder pane as empty.
---
---For an added (or deleted) file diffview puts `diffview://null` in one pane.
---That buffer still holds a single empty line, which would make `vim.diff`
---report a *change* of one line into N instead of an addition — the wrong sign
---and one phantom marked line.
---@param buf integer
---@return string[]
local function lines_of(buf)
  if vim.api.nvim_buf_get_name(buf):match '^diffview://null' then return {} end
  return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
end

---@param lines string[]
---@return string
local function to_diff_text(lines)
  if #lines == 0 then return '' end
  return table.concat(lines, '\n') .. '\n'
end

---Paint signs on both panes of a two-way diff.
---@param base integer buffer on the left
---@param target integer buffer on the right
function M.paint(base, target)
  if not (vim.api.nvim_buf_is_valid(base) and vim.api.nvim_buf_is_valid(target)) then return end

  clear(base)
  clear(target)
  tracked[base], tracked[target] = true, true

  local a = lines_of(base)
  local b = lines_of(target)

  local ok, hunks = pcall(vim.diff, to_diff_text(a), to_diff_text(b), {
    result_type = 'indices',
    algorithm = 'histogram',
    ctxlen = 0,
  })
  if not ok or type(hunks) ~= 'table' then return end

  -- Each entry is { base_start, base_count, target_start, target_count }, 1-indexed.
  for _, hunk in ipairs(hunks) do
    local a_start, a_count, b_start, b_count = hunk[1], hunk[2], hunk[3], hunk[4]

    if a_count > 0 and b_count > 0 then
      -- Modified in place.
      for i = 0, a_count - 1 do
        put(base, a_start + i, 'change')
      end
      for i = 0, b_count - 1 do
        put(target, b_start + i, 'change')
      end
    elseif b_count > 0 then
      -- Added on the target side only: nothing to mark on the base pane.
      for i = 0, b_count - 1 do
        put(target, b_start + i, 'add')
      end
    else
      -- Removed: mark the base lines, and anchor one marker on the target pane.
      for i = 0, a_count - 1 do
        put(base, a_start + i, 'delete')
      end
      -- A whole-file deletion leaves a placeholder pane with nothing to anchor
      -- to; the marks on the base pane already tell the story.
      if #b > 0 then
        if b_start == 0 then
          put(target, 1, 'topdelete')
        else
          put(target, b_start, 'delete')
        end
      end
    end
  end
end

---Repaint the current two-way diff, if there is one.
function M.refresh()
  local base, target = panes()
  if base and target then M.paint(base, target) end
end

---Drop every sign this module has placed.
function M.clear_all()
  for buf in pairs(tracked) do
    clear(buf)
  end
  tracked = {}
end

return M
