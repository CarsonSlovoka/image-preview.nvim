# image-preview.nvim

在 Neovim 中預覽圖片的輕量外掛。優先使用 Kitty Graphics Protocol (KGP) 在終端機內直接顯示圖片，若不支援則自動回退到外部工具。支援多張圖片同時顯示與自訂位置／大小。

## 功能

- 支援 Normal 模式：將游標放在 `(圖片路徑)` 括號內即可預覽（支援同一行內的巢狀括號）
- 支援 Visual 模式：選取單行路徑後預覽
- 優先使用終端機內建的 Kitty Graphics Protocol 顯示（需 Neovim 0.13+ 與支援的終端）
- PNG 可直接顯示；其他常見圖片格式會透過 `ffmpeg` 轉換後顯示
- SVG 需安裝 `rsvg-convert`（`brew install librsvg`）才會處理；沒有則跳過
- 自動置中並依視窗大小縮放（可自訂）
- 支援多張圖片同時顯示，並可指定每張的位置與大小
- 互動調整模式：`:ImagePreviewAdjust` 可用按鍵即時移動／縮放圖片
- 離開 buffer / window、調整視窗大小或離開 Neovim 時自動關閉一般預覽
- 剪貼簿圖片（`:ClipboardImage`）為持久顯示，不隨 buffer 切換關閉
- 不支援 KGP 時，自動回退到外部預覽工具
- 可選啟用 oil.nvim 支援
- 可選啟用游標停留自動預覽（例如 Markdown `![]()`）
- 可選支援 Markdown 中的 ```mermaid 區塊（需安裝 `mmdr`）
- 可選支援 Markdown 中的 ```svg 區塊（需安裝 `rsvg-convert`）
- 可選支援 Markdown 中的遠端圖片 `![](https://...)`（需安裝 `curl`，預設開啟）

## 需求

- Neovim 0.10+（建議 0.13+ 以使用終端內顯示）
- 若要使用終端內顯示：終端機需支援 Kitty Graphics Protocol
- 外部回退工具（依作業系統）：
  - **macOS**：內建 Preview
  - **Linux**：優先 `swayimg`，其次 `chafa`（需自行定義 `:Chafa` 指令）
  - 其他系統：目前無內建外部工具支援
- 非 PNG 格式轉換：需安裝 `ffmpeg`（可選）
- SVG 檔案與 ```svg 區塊：需安裝 `rsvg-convert`（可選，`brew install librsvg`）
- 遠端圖片（`![](https://...)`）：需安裝 `curl`（可選）；非 PNG 格式另需 `ffmpeg`
- oil.nvim 支援（可選）：需已安裝並載入 oil.nvim

## 安裝

```lua
vim.pack.add({ "https://github.com/CarsonSlovoka/image-preview.nvim" })
```

## 設定

```lua
require("image-preview").setup({
  oil_support = false,          -- 是否在 oil.nvim buffer 中支援預覽
  mermaid = {                   -- Mermaid 圖表預覽設定（需安裝 mmdr）
    enabled = true,             -- 是否啟用
    cache = false,              -- 是否使用快取（預設 false，純記憶體渲染）
    auto_file = true,           -- 是否自動預覽 .mmd / .mermaid 檔案（或 filetype=mermaid）
  },
  svg = {                       -- SVG 程式碼區塊預覽設定（需安裝 rsvg-convert）
    enabled = true,             -- 是否啟用
    -- memory_cache_max = 32,   -- 記憶體快取張數上限（0 = 無上限）
  },
  remote = {                    -- 遠端圖片預覽（Markdown ![](https://...)）
    enabled = true,             -- 是否啟用
    max_size = 3 * 1024 * 1024, -- 最大下載大小（位元組，預設 3MB）
    timeout = 1500,             -- 超時（毫秒）
    -- memory_cache_max = 32,   -- 記憶體快取張數上限（0 = 無上限）
  },

  -- 預設位置與大小（可被 show / update 的 opts 覆寫）
  default = {
    placement = "top-right",       -- "center" | "top" | "bottom" | "top-left" | "top-right" | "bottom-left" | "bottom-right"
                                -- 或自訂函式 function(img_w, img_h, cols, rows) return {row, col, width, height} end
    -- row = 2,                 -- 指定絕對位置時會優先於 placement
    -- col = 5,
    -- width = 40,              -- 不指定則自動依圖片比例縮放
    -- height = 20,
  },
})
```

## 使用方式

### 基本 toggle（相容舊用法）

```lua
vim.keymap.set({ "n", "v" }, "<leader>gi", require("image-preview").toggle, { desc = "預覽或關閉圖片" })
```

- 有任何預覽開啟時會全部關閉；否則顯示游標下或選取的圖片。

### 指令與選單

提供 `:ImagePreview` 主指令（subcommand 風格）與互動選單，方便操作自動預覽與快取，不需每次打長的 `require(...)`。

```vim
" 自動預覽
:ImagePreview auto enable
:ImagePreview auto disable
:ImagePreview auto toggle

" 快取（第二個參數可省略，預設 all）
:ImagePreview cache count
:ImagePreview cache count mermaid
:ImagePreview cache clear svg
:ImagePreview cache clear remote
:ImagePreview cache clear all

" 開啟動作選單
:ImagePreview menu
```

選單會用 `vim.ui.select` 顯示目前狀態，項目包含：

- Auto preview: ON/OFF（選取後切換）
- Mermaid / SVG / Remote cache 數量（選取後清空）
- Checkhealth

Lua 中也可直接呼叫：

```lua
require("image-preview").menu()
require("image-preview").toggle_auto()
```

### 顯示多張與自訂位置

```lua
local ip = require("image-preview")

-- 顯示游標下的圖片（預設置中、自動大小）
ip.show_under_cursor()

-- 指定絕對路徑與位置／大小
local id1 = ip.show("/path/to/a.png", { row = 2, col = 5, width = 40, height = 20 })
local id2 = ip.show("/path/to/b.png", { row = 2, col = 50 })

-- 關閉特定一張
ip.close(id1)

-- 關閉全部
ip.close()
```

`show` 的 `opts` 可選欄位（會覆寫 setup 的 default）：

- `row`, `col`：顯示位置（字元格）。若同時指定則優先於 `placement`。
- `width`, `height`：顯示大小。若不指定則依圖片比例與視窗自動縮放。
- `placement`：`"center"` / `"top"` / `"bottom"` / `"top-left"` / `"top-right"` / `"bottom-left"` / `"bottom-right"`，或自訂函式。

### 動態調整位置與大小

顯示後若對位置或大小不滿意，可即時調整：

```lua
local id = require("image-preview").show_under_cursor()

-- 移動特定一張
require("image-preview").update(id, { row = 5, col = 10 })

-- 改大小
require("image-preview").update(id, { width = 60, height = 30 })

-- 改用其他位置策略
require("image-preview").update(id, { placement = "top-right" })

-- id 為 nil 時：
-- 1. 套用到所有目前開啟的預覽
-- 2. 同步更新預設設定，之後用 toggle 或 autocmd 自動預覽也會使用這些值
require("image-preview").update(nil, { placement = "top", width = 40 })
```

#### 互動調整模式（推薦）

開啟任一張預覽後，執行：

```vim
:ImagePreviewAdjust
```

或在 Lua 中呼叫 `require("image-preview").adjust()`。

- **只有一張圖片**：直接進入按鍵調整模式（等同調整全部並更新預設）。
- **有多張圖片**：先用 `vim.ui.select` 選擇目標。第一個選項永遠是 `All (update defaults)`，之後是各張圖片（顯示 `id`、來源、目前的 row/col/width/height）。

進入按鍵模式後可用以下按鍵**即時**調整（圖片會立刻移動／縮放）：

| 按鍵 | 動作 |
|------|------|
| `h` / `l` / `←` / `→` | 左右移動 |
| `j` / `k` / `↓` / `↑` | 上下移動 |
| `+` / `=` | 寬度 +2 |
| `-` / `_` | 寬度 -2 |
| `]` / `>` | 高度 +1 |
| `[` / `<` | 高度 -1 |
| `p` | 循環切換 placement 預設位置 |
| `<CR>` | 確認 |
| `q` / `<Esc>` | 取消並還原進入前的狀態 |

- 選擇 **All** 並確認後：會同步更新預設設定，之後的 `toggle` 與自動預覽也會套用。
- 選擇 **特定 id** 並確認後：只調整那一張，不影響其他圖片也不改預設設定（適合 `:ClipboardImage` 新增多張後個別微調）。

命令列會顯示目前目標與 `row` / `col` / `width` / `height`。

### 剪貼簿圖片（持久顯示）

需要終端機支援 OSC 5522（剪貼簿讀取）與 Kitty Graphics Protocol。

```vim
" 用預設位置與大小（置中、自動縮放）顯示剪貼簿圖片
:ClipboardImage

" 指定絕對位置與大小：row col width height
:ClipboardImage 1 60 40 20
:ClipboardImage 30 10 50 25
```

- 每次呼叫都會新增一張圖片，並在訊息中顯示其 id。
- 這些圖片為 **persistent**：切換 buffer / window 或調整視窗大小都不會自動關閉。
- 可用一般 API 管理：

```lua
local ip = require("image-preview")
-- 關閉特定一張（id 從上面訊息取得）
ip.close(id)
-- 或移動／調整大小
ip.update(id, { row = 5, col = 10 })
```

關閉指令：

```vim
" 關閉所有由 :ClipboardImage 建立的圖片
:ClipboardImageClose

" 關閉指定 id
:ClipboardImageClose 3
```

離開 Neovim 時會一併清除。

也可以綁定快捷鍵方便操作，例如：

```lua
local ip = require("image-preview")
-- 假設只有一張，或自行記錄 id
vim.keymap.set("n", "<leader>ih", function()
  -- 範例：把最近一張往上移（需自行維護 id）
end)
```

### oil.nvim

若在 `setup` 中設定 `oil_support = true`：

- 在 oil buffer 中可使用 `toggle` / `show_under_cursor` 預覽游標下的檔案。
- 若同時啟用 `enable_auto()`，游標停留在圖片檔（依副檔名判斷）上時會自動預覽，移開時自動關閉。

```lua
require("image-preview").setup({
  oil_support = true,
})
require("image-preview").enable_auto()
```

### 游標停留自動預覽

方便用 autocmd 的方式，讓游標停留在圖片路徑上時自動顯示，離開時自動關閉。

```lua
-- 預設已內建 Markdown `![alt](path)` / `![](path)` 偵測
require("image-preview").enable_auto({
  filetypes = { "markdown" },   -- 可選，限制檔案類型
  -- hold_event = "CursorHold", -- 預設
  -- leave_events = { "CursorMoved", "CursorMovedI" },
})

-- 自訂路徑取得函式（回傳原始路徑字串即可，會自動正規化）
require("image-preview").enable_auto({
  get_path = function()
    -- 自己的邏輯，回傳 path 或 nil
    local line = vim.api.nvim_get_current_line()
    -- ...
    return some_path
  end,
})

-- 停用
require("image-preview").disable_auto()
```

建議搭配 `vim.o.updatetime = 300`（或更小）讓 `CursorHold` 反應更快。

### Mermaid 圖表預覽

若已安裝 [`mmdr`](https://github.com/1jehuang/mermaid-rs-renderer)（`mermaid-rs-renderer`），並在 `setup()` 中啟用 Mermaid，則：

- 游標停留在 Markdown 的 ```mermaid 區塊上時，會自動渲染並顯示圖表。
- 開啟 `.mmd` / `.mermaid` 檔案（或 `filetype=mermaid`）時，會把整份內容當成 Mermaid 來源渲染（`mermaid.auto_file = true` 時）。
- 若啟用 `oil_support`，在 oil buffer 中游標停留在 `.mmd` / `.mermaid` 檔案上也會同樣預覽。

```lua
require("image-preview").setup({
  mermaid = {
    enabled = true,   -- 預設 true
    cache = false,    -- 預設 false（純記憶體，不寫檔）
    auto_file = true, -- 預設 true（自動預覽 .mmd / .mermaid 檔）
  },
})
require("image-preview").enable_auto({
  filetypes = { "markdown" },  -- .mmd / .mermaid 檔（或 filetype=mermaid）即使不在此清單也會預覽
})
```

- 預設輸出 PNG。
- **`cache = false`（預設）**：全程在記憶體中進行（`mmdr` 輸出 SVG → `rsvg-convert` 轉成 PNG），不產生任何臨時檔或快取檔。需要安裝 `rsvg-convert`（`librsvg`）。
- **`cache = true`**：渲染結果會快取在 `stdpath("cache")/image-preview/mermaid/`。從快取讀取時，會在本次 session 第一次通知該檔案的完整路徑。
- 沒安裝 `mmdr` 時會自動跳過，不影響其他圖片預覽。
- 位置與大小沿用 `setup()` 中的 `default` 設定。

安裝 `mmdr`：

```bash
cargo install mermaid-rs-renderer
```

無快取模式還需要：

```bash
# macOS
brew install librsvg
# 或 Debian/Ubuntu
sudo apt install librsvg2-bin
```

### SVG 程式碼區塊預覽

若已安裝 `rsvg-convert`（`librsvg`），並在 `setup()` 中啟用 SVG（預設啟用），則游標停留在 Markdown 的 ```svg 區塊上時，會將區塊內容轉成 PNG 並顯示。

```lua
require("image-preview").setup({
  svg = {
    enabled = true,            -- 預設 true
    -- memory_cache_max = 32,  -- 記憶體快取張數上限（0 = 無上限）
  },
})
require("image-preview").enable_auto({
  filetypes = { "markdown" },
})
```

- 需安裝 `rsvg-convert`（`brew install librsvg` 或 `apt install librsvg2-bin`）。
- 內容會在記憶體中轉換（`rsvg-convert` → PNG bytes），不寫入磁碟。
- 有簡單的內容雜湊快取，避免同一段 SVG 重複轉換。
- 沒安裝 `rsvg-convert` 時會自動跳過。
- 位置與大小沿用 `setup()` 中的 `default` 設定。

### 遠端圖片預覽

若已安裝 `curl`，並在 `setup()` 中啟用遠端圖片（預設啟用），則游標停留在 Markdown 的 `![](https://...)` 或 `![alt](http://...)` 上時，會非同步下載並顯示。

```lua
require("image-preview").setup({
  remote = {
    enabled = true,             -- 預設 true
    max_size = 3 * 1024 * 1024, -- 最大下載大小（預設 3MB）
    timeout = 1500,             -- 超時毫秒（預設 1500）
    -- memory_cache_max = 32,   -- 記憶體快取張數上限（0 = 無上限）
  },
})
require("image-preview").enable_auto({
  filetypes = { "markdown" },
})
```

- 僅允許 `http://` 與 `https://`。
- 阻擋 `localhost`、`127.0.0.1`、私有 IP（含解析後檢查），且 `curl` 使用 `--max-redirs 0`。
- 支援 PNG、JPEG、WebP。非 PNG 會透過 `ffmpeg` 轉成 PNG 後顯示。
- 下載結果快取在記憶體中（URL → PNG bytes），同一張圖第二次 hover 幾乎瞬間。
- 失敗（超時、超過大小、不支援格式、被阻擋等）會以 `vim.notify` 通知一次。
- 需安裝 `curl`；非 PNG 格式另需 `ffmpeg`。
- 位置與大小沿用 `setup()` 中的 `default` 設定。

可用 API 管理快取：

```lua
local ip = require("image-preview")
ip.remote_memory_cache_count()   -- 目前快取張數
ip.clear_remote_memory_cache()   -- 清空
```

## 運作方式

1. 從游標位置、視覺選取或（若啟用）oil 取得圖片路徑
2. 檢查檔案是否可讀取
3. 若 Neovim 版本與終端支援 KGP：
   - 第一次會發送能力查詢（`a=q`，不會顯示測試圖），結果會快取下來
   - 之後若已知不支援，會直接使用外部工具，不再等待 350ms
   - 支援則讀取圖片（非 PNG 會用 ffmpeg 轉成 PNG）並透過 `vim.ui.img` 顯示
4. 不支援或失敗時，自動呼叫外部工具預覽

## Health Check

執行以下指令檢查環境與依賴：

```vim
:checkhealth image-preview
```

會檢查：

- Neovim 版本（建議 0.13+）
- `vim.ui.img` API 是否可用
- `ffmpeg`（非 PNG 轉換）
- 作業系統對應的外部回退工具（macOS Preview / Linux swayimg 或 chafa）
- oil.nvim 整合（若已啟用）
- `mmdr`（Mermaid 圖表渲染，若已啟用）
- `rsvg-convert`（SVG 檔案與 ```svg 區塊預覽）
- `curl`（遠端圖片預覽，若已啟用）
- 剪貼簿 OSC 5522 相關提示

## 授權

MIT License — Copyright (c) 2026 Carson Tseng
