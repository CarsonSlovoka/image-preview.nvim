# image-preview.nvim

在 Neovim 中預覽圖片的輕量外掛。優先使用 Kitty Graphics Protocol (KGP) 在終端機內直接顯示圖片，若不支援則自動回退到外部工具。

## 功能

- 支援 Normal 模式：將游標放在 `(圖片路徑)` 括號內即可預覽（支援同一行內的巢狀括號）
- 支援 Visual 模式：選取單行路徑後預覽
- 優先使用終端機內建的 Kitty Graphics Protocol 顯示（需 Neovim 0.13+ 與支援的終端）
- PNG 可直接顯示；其他常見圖片格式會透過 `ffmpeg` 轉換後顯示
- 自動置中並依視窗大小縮放
- 離開 buffer / window、調整視窗大小或離開 Neovim 時自動關閉預覽
- 不支援 KGP 時，自動回退到外部預覽工具

## 需求

- Neovim 0.10+（建議 0.13+ 以使用終端內顯示）
- 若要使用終端內顯示：終端機需支援 Kitty Graphics Protocol
- 外部回退工具（依作業系統）：
  - **macOS**：內建 Preview
  - **Linux**：優先 `swayimg`，其次 `chafa`（需自行定義 `:Chafa` 指令）
  - 其他系統：目前無內建外部工具支援
- 非 PNG 格式轉換：需安裝 `ffmpeg`（可選）

## 安裝

```lua
vim.pack.add({ "https://github.com/CarsonSlovoka/image-preview.nvim" })
```

---

也可自行管理, 例如:

將此資料夾放到 `~/.local/share/nvim/site/pack/*/start/`

```lua
vim.cmd.packadd("image-preview.nvim")
```

## 使用方式

```lua
-- 建議綁定快捷鍵
vim.keymap.set({ "n", "v" }, "<leader>gi", require("image-preview").toggle, { desc = "預覽或關閉圖片" })
```

- **Normal 模式**：將游標移到 `(path/to/image.png)` 的括號內，按下快捷鍵
- **Visual 模式**：選取單行圖片路徑後按下快捷鍵
- 再次按下快捷鍵即可關閉預覽
- 也可直接呼叫：
  - `require("image-preview").toggle()`
  - `require("image-preview").close()`

## 運作方式

1. 從游標位置或視覺選取取得圖片路徑（會處理 `~` 與相對路徑）
2. 檢查檔案是否可讀取
3. 若 Neovim 版本與終端支援 KGP：
   - 第一次會發送能力查詢（`a=q`，不會顯示測試圖），結果會快取下來
   - 之後若已知不支援，會直接使用外部工具，不再等待 350ms
   - 支援則讀取圖片（非 PNG 會用 ffmpeg 轉成 PNG）並透過 `vim.ui.img` 顯示
4. 不支援或失敗時，自動呼叫外部工具預覽

## 授權

MIT License — Copyright (c) 2026 Carson Tseng
