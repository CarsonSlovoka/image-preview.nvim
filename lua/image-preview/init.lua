--- image-preview.nvim
--- 在 Neovim 中預覽圖片。優先使用 Kitty Graphics Protocol (KGP) 進行終端內顯示，
--- 否則回退到外部工具。支援多張圖片與自訂位置。
---
--- @module image-preview
local core = require("image-preview.core")
local config = require("image-preview.config")

local M = {}

--- 初始化設定
--- @param opts? table
function M.setup(opts)
  config.setup(opts)
end

--- 顯示圖片
--- @param path string 圖片絕對路徑
--- @param opts? table {row?: number, col?: number, width?: number, height?: number}
--- @return integer|nil 圖片 session id（可用於之後關閉）
function M.show(path, opts)
  return core.show(path, opts)
end

--- 顯示游標下或選取的圖片
--- @param opts? table
--- @return integer|nil
function M.show_under_cursor(opts)
  return core.show_under_cursor(opts)
end

--- 關閉圖片
--- @param id? integer 指定 id 則關閉該張，否則關閉全部
function M.close(id)
  core.close(id)
end

--- 切換預覽（相容舊用法：有任何開啟則全部關閉，否則顯示游標下的圖片）
function M.toggle()
  if core.has_any() then
    M.close()
  else
    M.show_under_cursor()
  end
end

return M
