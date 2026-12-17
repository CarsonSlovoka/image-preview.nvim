--- 設定管理
--- @class image-preview.DefaultOpts
--- @field placement? "center"|"top"|"bottom"|"top-left"|"top-right"|"bottom-left"|"bottom-right"|fun(w: number, h: number, cols: number, rows: number): {row: number, col: number, width: number, height: number}
--- @field row? number
--- @field col? number
--- @field width? number
--- @field height? number

--- @class image-preview.MermaidOpts
--- @field enabled boolean 是否啟用 Mermaid 圖表預覽（需安裝 mmdr）
--- @field cache boolean 是否使用快取（預設 false，避免寫入磁碟）
--- @field memory_cache_max? integer 記憶體快取張數上限（僅在 cache = false 時生效，預設 32，0 表示無上限）
--- @field auto_file? boolean 是否自動預覽 .mmd / .mermaid 檔案（或 filetype=mermaid），預設 true

--- @class image-preview.SvgOpts
--- @field enabled boolean 是否啟用 SVG 程式碼區塊預覽（需安裝 rsvg-convert）
--- @field memory_cache_max? integer 記憶體快取張數上限（預設 32，0 表示無上限）

--- @class image-preview.RemoteOpts
--- @field enabled boolean 是否啟用遠端圖片預覽（Markdown ![](https://...)）
--- @field max_size integer 最大下載大小（位元組，預設 3MB）
--- @field timeout integer 超時毫秒數（預設 1500）
--- @field memory_cache_max? integer 記憶體快取張數上限（預設 32，0 表示無上限）

--- @class image-preview.Config
--- @field oil_support boolean 是否啟用 oil.nvim 支援
--- @field mermaid image-preview.MermaidOpts Mermaid 相關設定
--- @field svg image-preview.SvgOpts SVG 程式碼區塊相關設定
--- @field remote image-preview.RemoteOpts 遠端圖片相關設定
--- @field default image-preview.DefaultOpts 預設位置與大小
local M = {}

--- @type image-preview.Config
local defaults = {
  oil_support = false,
  mermaid = {
    enabled = true,        -- 有安裝 mmdr 時才會真正生效
    cache = false,         -- 預設不使用快取
    memory_cache_max = 32, -- 記憶體快取張數上限（0 = 無上限）
    auto_file = true,      -- 自動預覽 .mmd / .mermaid 檔案
  },
  svg = {
    enabled = true,        -- 有安裝 rsvg-convert 時才會真正生效
    memory_cache_max = 32, -- 記憶體快取張數上限（0 = 無上限）
  },
  remote = {
    enabled = true,             -- 預覽 Markdown 中的 http(s) 圖片
    max_size = 3 * 1024 * 1024, -- 3MB
    timeout = 1500,             -- 毫秒
    memory_cache_max = 32,      -- 記憶體快取張數上限（0 = 無上限）
  },
  default = {
    placement = "top-right",
    -- row, col, width, height 留空表示自動
  },
}

--- @type image-preview.Config
M.options = vim.deepcopy(defaults)

--- 套用使用者設定
--- @param opts? image-preview.Config
function M.setup(opts)
  opts = opts or {}
  -- 相容舊寫法：mermaid = true/false
  if type(opts.mermaid) == "boolean" then
    opts.mermaid = { enabled = opts.mermaid }
  end
  M.options = vim.tbl_deep_extend("force", defaults, opts)
end

return M

