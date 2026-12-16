--- Mermaid 圖表渲染（透過 mmdr）
--- 將 Markdown 中的 ```mermaid 區塊渲染成 png，再交給 core 顯示。
---
--- Note: 當前只能用png, 如果改用svg時會有問題
---
local api = vim.api
local config = require("image-preview.config")

local M = {}

local cache_dir = vim.fs.joinpath(vim.fn.stdpath("cache"), "image-preview", "mermaid")

--- 確保快取目錄存在
local function ensure_cache_dir()
  vim.fn.mkdir(cache_dir, "p")
end

--- 簡單內容雜湊（優先 sha256sum，否則退回長度+前綴）
--- @param content string
--- @return string
local function content_hash(content)
  if vim.fn.executable("sha256sum") == 1 then
    local out = vim.fn.system("sha256sum", content)
    local hash = out and out:match("^%w+")
    if hash and #hash >= 16 then
      return hash:sub(1, 16)
    end
  end
  -- fallback
  return string.format("%d_%s", #content, content:sub(1, 24):gsub("%W", "_"))
end

--- 從目前游標位置擷取 mermaid 區塊內容
--- @return string|nil
function M.extract_block()
  local buf = api.nvim_get_current_buf()
  local row = api.nvim_win_get_cursor(0)[1] -- 1-based
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)

  local start_line, end_line

  -- 向上找 ```mermaid
  for i = row, 1, -1 do
    local line = lines[i]
    if line and line:match("^%s*```%s*mermaid%s*$") then
      start_line = i
      break
    end
    -- 遇到其他 fence 就停止
    if line and line:match("^%s*```") and not line:match("mermaid") then
      break
    end
  end

  if not start_line then return nil end

  -- 向下找結束 ```
  for i = start_line + 1, #lines do
    local line = lines[i]
    if line and line:match("^%s*```%s*$") then
      end_line = i
      break
    end
  end

  if not end_line or end_line <= start_line + 1 then return nil end

  -- 擷取中間內容（不含 fence）
  local content_lines = {}
  for i = start_line + 1, end_line - 1 do
    content_lines[#content_lines + 1] = lines[i]
  end

  local content = table.concat(content_lines, "\n")
  if content:match("^%s*$") then return nil end

  return content
end

--- 將 mermaid 內容渲染成 png（有快取）
--- @param content string
--- @return string|nil path 渲染後的 png 路徑
function M.render(content)
  if not content or content == "" then return nil end
  if vim.fn.executable("mmdr") ~= 1 then
    return nil
  end

  ensure_cache_dir()
  local hash = content_hash(content)
  local out_path = vim.fs.joinpath(cache_dir, hash .. ".png")

  -- 已有快取
  if vim.fn.filereadable(out_path) == 1 then
    return out_path
  end

  -- 呼叫 mmdr
  local result = vim.fn.system({
    "mmdr",
    "-e", "png",
    "-o", out_path,
  }, content)

  -- 簡單檢查是否成功
  if vim.v.shell_error ~= 0 or vim.fn.filereadable(out_path) ~= 1 then
    -- 失敗時清掉可能的半成品
    pcall(vim.fn.delete, out_path)
    local msg = "mmdr failed to render Mermaid diagram"
    if result and result ~= "" then
      msg = msg .. ":\n" .. result
    else
      msg = msg .. " (exit code " .. tostring(vim.v.shell_error) .. ")"
    end
    vim.notify(msg, vim.log.levels.ERROR)
    return nil
  end

  return out_path
end

--- 如果目前游標在 mermaid 區塊內，回傳渲染後的圖片路徑
--- @return string|nil
function M.get_image_path()
  if not config.options.mermaid then return nil end
  local content = M.extract_block()
  if not content then return nil end
  return M.render(content)
end

return M
