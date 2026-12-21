-- nvim-treesitter-textobjects extras on top of mini.ai.
-- Method/class yank stays on the custom walker (`am`/`ac`); this plugin
-- supplies queries + move/swap. Do not map `am`/`ac` here — that would
-- override mini.ai. Do not map `]m` (Aerial) or `]c` (gitsigns).
require('nvim-treesitter-textobjects').setup {
  select = {
    lookahead = true,
  },
  move = {
    set_jumps = true,
  },
}

local move = require 'nvim-treesitter-textobjects.move'
local swap = require 'nvim-treesitter-textobjects.swap'

local function map_move(lhs, fn, query, desc)
  vim.keymap.set({ 'n', 'x', 'o' }, lhs, function() fn(query, 'textobjects') end, { desc = desc, silent = true })
end

map_move(']f', move.goto_next_start, '@function.outer', 'Next method start')
map_move('[f', move.goto_previous_start, '@function.outer', 'Previous method start')
map_move(']F', move.goto_next_end, '@function.outer', 'Next method end')
map_move('[F', move.goto_previous_end, '@function.outer', 'Previous method end')
map_move(']k', move.goto_next_start, '@class.outer', 'Next class start')
map_move('[k', move.goto_previous_start, '@class.outer', 'Previous class start')
map_move(']o', move.goto_next_start, '@loop.outer', 'Next loop')
map_move('[o', move.goto_previous_start, '@loop.outer', 'Previous loop')

vim.keymap.set('n', '<A-l>', function() swap.swap_next '@parameter.inner' end, { desc = 'Swap next argument' })

vim.keymap.set('n', '<A-h>', function() swap.swap_previous '@parameter.inner' end, { desc = 'Swap previous argument' })
