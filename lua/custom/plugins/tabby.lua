-- Tab management built on native Neovim tabpages.
-- tabby.nvim renders the tabline and provides tab names, jump mode and a window picker.

vim.pack.add {
  { src = 'https://github.com/nanozuki/tabby.nvim', version = vim.version.range '2.*' },
}

-- Keep the tabline visible even when there is only one tab.
vim.o.showtabline = 2

-- Persist renamed tabs in :mksession files (tabby stores names in vim.g).
vim.opt.sessionoptions:append 'globals'

-- tab_only: the tabline is the tab *label*. Other presets also list window
-- filenames, so a rename looks like it did nothing.
require('tabby').setup {
  preset = 'tab_only',
  option = {
    nerdfont = vim.g.have_nerd_font,
  },
}

-- Ensure the tabline hook exists even if setup ran before VimEnter.
require('tabby.tabline').init()

local tab_name = require 'tabby.feature.tab_name'

local function tab_count() return #vim.api.nvim_list_tabpages() end

local function new_tab() vim.cmd 'tabnew' end

local function rename_tab()
  vim.ui.input({ prompt = 'Tab name: ', default = tab_name.get_raw(0) }, function(input)
    if input == nil then return end
    tab_name.set(0, input)
  end)
end

local function reset_tab_name() tab_name.set(0, '') end

local function close_tab()
  if tab_count() == 1 then
    vim.notify('Cannot close the last tab', vim.log.levels.WARN)
    return
  end
  vim.cmd 'tabclose'
end

local function close_other_tabs()
  if tab_count() > 1 then vim.cmd 'tabonly' end
end

local function move_tab(direction)
  local current = vim.api.nvim_tabpage_get_number(0)
  if (direction == 'left' and current == 1) or (direction == 'right' and current == tab_count()) then return end
  vim.cmd(direction == 'left' and 'tabmove -1' or 'tabmove +1')
end

local function goto_tab(number)
  if number <= tab_count() then vim.cmd('tabnext ' .. number) end
end

local function tabby_command(command)
  return function()
    local ok, err = pcall(vim.cmd, 'Tabby ' .. command)
    if not ok then vim.notify(err, vim.log.levels.ERROR) end
  end
end

local map = function(keys, rhs, desc, mode) vim.keymap.set(mode or 'n', keys, rhs, { desc = desc, silent = true }) end

-- Create, rename and close.
map('<leader><tab>n', new_tab, 'New tab')
map('<leader><tab>r', rename_tab, 'Rename tab')
map('<leader><tab>R', reset_tab_name, 'Reset tab name')
map('<leader><tab>c', close_tab, 'Close tab')
map('<leader><tab>o', close_other_tabs, 'Close other tabs')

-- Navigate.
map('<leader><tab>[', '<cmd>tabprevious<CR>', 'Previous tab')
map('<leader><tab>]', '<cmd>tabnext<CR>', 'Next tab')
map('<leader><tab>h', '<cmd>tabprevious<CR>', 'Previous tab')
map('<leader><tab>l', '<cmd>tabnext<CR>', 'Next tab')
map('<leader><tab><Tab>', '<cmd>tabnext<CR>', 'Next tab')
map('<leader><tab><S-Tab>', '<cmd>tabprevious<CR>', 'Previous tab')
map('<leader><tab>f', '<cmd>tabfirst<CR>', 'First tab')
map('<leader><tab>L', '<cmd>tablast<CR>', 'Last tab')

-- NOTE: no `]t` / `[t` here on purpose. Those are neotest's "next/previous
-- failing test" in this config (see lua/custom/plugins/neotest.lua); mapping
-- them to tab navigation silently broke test jumping depending on load order.

-- Move.
map('<leader><tab>,', function() move_tab 'left' end, 'Move tab left')
map('<leader><tab>.', function() move_tab 'right' end, 'Move tab right')
map('<leader><tab><', function() move_tab 'left' end, 'Move tab left')
map('<leader><tab>>', function() move_tab 'right' end, 'Move tab right')

-- Direct access.
for i = 1, 9 do
  map('<leader><tab>' .. i, function() goto_tab(i) end, 'Go to tab ' .. i)
end

-- Tabby extras.
map('<leader><tab>j', tabby_command 'jump_to_tab', 'Jump to tab')
map('<leader><tab>w', tabby_command 'pick_window', 'Pick window in tabs')
