--- image-preview.nvim
--- 在 Neovim 中預覽圖片。優先使用 Kitty Graphics Protocol (KGP) 進行終端內顯示，
--- 否則回退到外部工具。支援多張圖片與自訂位置。
---
--- @module image-preview
local core = require("image-preview.core")
local config = require("image-preview.config")
local auto = require("image-preview.auto")
local clipboard = require("image-preview.clipboard")
local adjust = require("image-preview.adjust")
local commands = require("image-preview.commands")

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

--- 動態調整已顯示圖片的位置或大小
--- @param id? integer 指定 id 則只更新該張；nil 則更新全部目前顯示的，並同步更新預設（影響之後的 toggle / 自動預覽）
--- @param opts table {row?, col?, width?, height?, placement?}
function M.update(id, opts)
  core.update(id, opts)
end

--- 進入互動調整模式（即時按鍵移動／縮放，<CR> 確認，q/<Esc> 取消）
function M.adjust()
  adjust.start()
end

--- 切換預覽（相容舊用法：有任何開啟則全部關閉，否則顯示游標下的圖片）
function M.toggle()
  if core.has_any() then
    M.close()
  else
    M.show_under_cursor()
  end
end

--- 啟用游標停留自動預覽
--- @param opts? table
---   opts.get_path? fun(): string|nil
---   opts.filetypes? string[]
---   opts.hold_event? string
---   opts.leave_events? string[]
function M.enable_auto(opts)
  auto.enable(opts)
end

--- 停用自動預覽
function M.disable_auto()
  auto.disable()
end

--- 切換自動預覽
--- @param opts? table
function M.toggle_auto(opts)
  auto.toggle(opts)
end

--- 是否已啟用自動預覽
--- @return boolean
function M.is_auto_enabled()
  return auto.is_enabled()
end

--- 開啟動作選單
function M.menu()
  commands.menu()
end

--- 回傳目前 Mermaid 記憶體快取張數
--- @return integer
function M.memory_cache_count()
  return require("image-preview.mermaid").memory_cache_count()
end

--- 清空 Mermaid 記憶體快取
function M.clear_memory_cache()
  require("image-preview.mermaid").clear_memory_cache()
end

--- 回傳目前 SVG 程式碼區塊記憶體快取張數
--- @return integer
function M.svg_memory_cache_count()
  return require("image-preview.svg").memory_cache_count()
end

--- 清空 SVG 程式碼區塊記憶體快取
function M.clear_svg_memory_cache()
  require("image-preview.svg").clear_memory_cache()
end

--- 回傳目前遠端圖片記憶體快取張數
--- @return integer
function M.remote_memory_cache_count()
  return require("image-preview.remote").memory_cache_count()
end

--- 清空遠端圖片記憶體快取
function M.clear_remote_memory_cache()
  require("image-preview.remote").clear_memory_cache()
end

return M
