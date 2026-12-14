--- 設定管理
--- @class image-preview.Config
--- @field oil_support boolean 是否啟用 oil.nvim 支援
--- @field default_placement string|function 預設位置策略
local M = {}

--- @type image-preview.Config
local defaults = {
  oil_support = false,
  default_placement = "center",
}

--- @type image-preview.Config
M.options = vim.deepcopy(defaults)

--- 套用使用者設定
--- @param opts? image-preview.Config
function M.setup(opts)
  M.options = vim.tbl_deep_extend("force", defaults, opts or {})
end

return M
