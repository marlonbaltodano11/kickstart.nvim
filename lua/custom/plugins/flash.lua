vim.pack.add { 'https://github.com/folke/flash.nvim' }

require('flash').setup {
  modes = {
    -- Enhance f/t/F/T with labels; do not steal `s` (substitute).
    char = {
      enabled = true,
      jump_labels = true,
      label = { exclude = 'hjkliardc' },
    },
  },
}

vim.keymap.set({ 'n', 'x', 'o' }, '<leader>j', function() require('flash').jump() end, { desc = 'Flash jump' })

vim.keymap.set({ 'n', 'x', 'o' }, '<leader>J', function() require('flash').treesitter() end, { desc = 'Flash treesitter' })
