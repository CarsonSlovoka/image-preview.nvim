--- oil.nvim 整合（可選）
local M = {}

--- 嘗試從 oil buffer 取得游標下的檔案絕對路徑
--- @return string|nil
function M.get_path()
  local ok, oil = pcall(require, "oil")
  if not ok then
    return
  end
  local entry = oil.get_cursor_entry()
  if not entry or entry.type ~= "file" then
    return
  end
  local dir = oil.get_current_dir()
  if not dir then
    return
  end
  return vim.fs.joinpath(dir, entry.name)
end

return M
