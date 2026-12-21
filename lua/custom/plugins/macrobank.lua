-- Trial branch: macrobank.nvim on top of native macros (q{reg} records, @{reg}
-- plays), without nvim-recorder or NeoComposer. Compare against
-- feat/neocomposer-trial.
vim.pack.add { 'https://github.com/sahilsehwag/macrobank.nvim' }

require('custom.macrobank').setup()

vim.keymap.set('n', '<leader>mm', function() require('macrobank').open_live() end, { desc = '[M]acro registers: live editor' })
vim.keymap.set('n', '<leader>mb', function() require('macrobank').open_bank() end, { desc = '[M]acro [B]ank of saved macros' })
vim.keymap.set('n', '<leader>mp', '<cmd>MacroBankPlay<CR>', { desc = '[M]acro [P]lay a saved macro' })
