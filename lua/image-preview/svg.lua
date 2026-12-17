--- SVG 程式碼區塊預覽
--- 將 Markdown 中的 ```svg 區塊內容透過 rsvg-convert 轉成 PNG，再交給 core 顯示。
---
local api = vim.api
local config = require("image-preview.config")

local M = {}

local png_sig = "\137PNG\r\n\026\n"

--- 記憶體快取：key = content_hash, value = png bytes
local memory_cache = {}
--- FIFO 順序（最舊在前）
local memory_order = {}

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
  return string.format("%d_%s", #content, content:sub(1, 24):gsub("%W", "_"))
end

--- 用 treesitter 擷取游標所在的 svg 區塊內容
--- @return string|nil
local function extract_block_ts()
  local ok, node = pcall(vim.treesitter.get_node)
  if not ok or not node then
    return nil
  end

  -- 往上找到 fenced_code_block
  while node do
    if node:type() == "fenced_code_block" then
      break
    end
    node = node:parent()
  end
  if not node or node:type() ~= "fenced_code_block" then
    return nil
  end

  -- 確認語言是 svg
  local lang_node
  for child in node:iter_children() do
    if child:type() == "info_string" then
      for sub in child:iter_children() do
        if sub:type() == "language" then
          lang_node = sub
          break
        end
      end
      break
    end
  end

  if not lang_node then
    return nil
  end

  local lang = vim.treesitter.get_node_text(lang_node, 0)
  if not lang or lang:lower() ~= "svg" then
    return nil
  end

  -- 取出 code_fence_content
  for child in node:iter_children() do
    if child:type() == "code_fence_content" then
      local text = vim.treesitter.get_node_text(child, 0)
      if text and not text:match("^%s*$") then
        return text
      end
    end
  end

  return nil
end

--- 行掃描 fallback
--- @return string|nil
local function extract_block_fallback()
  local buf = api.nvim_get_current_buf()
  local row = api.nvim_win_get_cursor(0)[1] -- 1-based
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)

  local start_line, end_line

  -- 向上找 ```svg（大小寫不敏感）
  for i = row, 1, -1 do
    local line = lines[i]
    if line and line:match("^%s*```%s*[sS][vV][gG]%s*$") then
      start_line = i
      break
    end
    -- 遇到其他 fence 就停止
    if line and line:match("^%s*```") and not line:match("[sS][vV][gG]") then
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

--- 從目前游標位置擷取 svg 區塊內容（優先 treesitter，失敗則退回行掃描）
--- @return string|nil
function M.extract_block()
  local content = extract_block_ts()
  if content then
    return content
  end
  -- return extract_block_fallback()
  return nil
end

--- 將 SVG 內容轉成 PNG bytes（記憶體快取）
--- @param content string
--- @return string|nil png_data
local function render_to_memory(content)
  local hash = content_hash(content)
  local cached = memory_cache[hash]
  if cached then
    return cached
  end

  if vim.fn.executable("rsvg-convert") ~= 1 then
    vim.notify(
      "SVG code block preview requires rsvg-convert (librsvg).",
      vim.log.levels.WARN
    )
    return nil
  end

  -- 簡單檢查：內容應包含 <svg
  if not content:match("[<%s]svg[%s>]") and not content:match("^%s*<svg") then
    return nil
  end

  local ok, job = pcall(vim.system, {
    "rsvg-convert", "-f", "png",
  }, {
    stdin = content,
    text = false,
    timeout = 1500,
  })
  if not ok or not job then
    vim.notify("Failed to start rsvg-convert", vim.log.levels.ERROR)
    return nil
  end

  local result = job:wait()
  if not result or result.code ~= 0 or not result.stdout or result.stdout:sub(1, 8) ~= png_sig then
    local err = (result and result.stderr) or ""
    local msg = "Failed to convert SVG code block to PNG"
    if err ~= "" then
      msg = msg .. ": " .. err:gsub("\n", " "):sub(1, 200)
    end
    vim.notify(msg, vim.log.levels.ERROR)
    return nil
  end

  local png = result.stdout

  -- 寫入記憶體快取（帶張數上限與 FIFO 淘汰）
  local max = config.options.svg and config.options.svg.memory_cache_max
  if max == nil then max = 32 end
  if max > 0 then
    while #memory_order >= max do
      local oldest = table.remove(memory_order, 1)
      if oldest then
        memory_cache[oldest] = nil
      end
    end
  end
  memory_cache[hash] = png
  table.insert(memory_order, hash)

  return png
end

--- 根據內容渲染成預覽
--- @param content string
--- @return string|nil path, string|nil data
function M.render_content(content)
  local svg_opts = config.options.svg
  if not svg_opts or svg_opts.enabled == false then return nil, nil end
  if not content or content:match("^%s*$") then return nil, nil end

  local data = render_to_memory(content)
  return nil, data
end

--- 如果目前游標在 svg 區塊內，回傳預覽結果
--- @return string|nil path, string|nil data
function M.get_preview()
  local content = M.extract_block()
  if not content then return nil, nil end
  return M.render_content(content)
end

--- 回傳目前記憶體快取中的張數
--- @return integer
function M.memory_cache_count()
  return #memory_order
end

--- 清空記憶體快取
function M.clear_memory_cache()
  memory_cache = {}
  memory_order = {}
end

return M
