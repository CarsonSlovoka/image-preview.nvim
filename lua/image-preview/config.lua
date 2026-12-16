--- 設定管理
--- @class image-preview.DefaultOpts
--- @field placement? "center"|"top"|"bottom"|"top-left"|"top-right"|"bottom-left"|"bottom-right"|fun(w: number, h: number, cols: number, rows: number): {row: number, col: number, width: number, height: number}
--- @field row? number
--- @field col? number
--- @field width? number
--- @field height? number

--- @class image-preview.Config
--- @field oil_support boolean 是否啟用 oil.nvim 支援
--- @field mermaid boolean 是否啟用 Mermaid 圖表預覽（需安裝 mmdr）
--- @field default image-preview.DefaultOpts 預設位置與大小
local M = {}

--- @type image-preview.Config
local defaults = {
  oil_support = false,
  mermaid = true, -- 有安裝 mmdr 時才會真正生效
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
  M.options = vim.tbl_deep_extend("force", defaults, opts or {})
end

return M
