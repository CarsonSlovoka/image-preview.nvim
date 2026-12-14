# image-preview.nvim


## USAGE

```lua
vim.cmd.packadd("image-preview.nvim")
vim.keymap.set({ 'n', 'v' }, '<leader>gi', require("image-preview").toggle, { desc = '預覽或關閉圖片' })
```
