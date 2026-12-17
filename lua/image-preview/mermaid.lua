--- Mermaid 圖表渲染（透過 mmdr）
--- 將 Markdown 中的 ```mermaid 區塊渲染成 png，再交給 core 顯示。
---
--- Note: 當前只能用png, 如果改用svg時會有問題
---
local api = vim.api
local config = require("image-preview.config")

local M = {}

local cache_dir = vim.fs.joinpath(vim.fn.stdpath("cache"), "image-preview", "mermaid")
local png_sig = "\137PNG\r\n\026\n"

--- 已通知過的快取路徑（session 內只通知一次）
local notified_cache = {}

--- 記憶體快取：即使 mermaid.cache = false 也記在 RAM，避免同一張圖重複渲染
--- key = content_hash, value = png bytes
local memory_cache = {}
--- FIFO 順序（最舊在前）
local memory_order = {}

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

--- 用 treesitter 擷取游標所在的 mermaid 區塊內容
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

  -- 確認語言是 mermaid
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
  if not lang or lang:lower() ~= "mermaid" then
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

--- 原本的行掃描 fallback
--- @return string|nil
local function extract_block_fallback()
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

--- 從目前游標位置擷取 mermaid 區塊內容（優先 treesitter，失敗則退回行掃描）
--- @return string|nil
function M.extract_block()
  -- 優先嘗試 treesitter
  local content = extract_block_ts()
  if content then
    -- print("extract_block_ts")
    return content
  end

  -- -- fallback：原本的行掃描 (就不做了, vim.treesitter已經是內建的，理論上有的話它會找到)
  -- print("extract_block_fallback")
  -- return extract_block_fallback()
  return nil
end

--- 無快取：在記憶體中渲染成 PNG bytes（mmdr SVG → rsvg-convert PNG）
--- 成功後會寫入 memory_cache，同一 session 內相同內容直接回傳。
--- @param content string
--- @return string|nil png_data
local function render_to_memory(content)
  local hash = content_hash(content)
  local cached = memory_cache[hash]
  if cached then
    return cached
  end

  -- 1. mmdr 輸出 SVG 到記憶體
  local ok, job = pcall(vim.system, {
    "mmdr", "-e", "svg", "-i", "-",
  }, {
    stdin = content,
    text = true,
  })
  if not ok or not job then
    vim.notify("Failed to start mmdr", vim.log.levels.ERROR)
    return nil
  end
  local result = job:wait()
  if not result or result.code ~= 0 or not result.stdout or #result.stdout < 20 then
    local err = (result and result.stderr) or ""
    local msg = "mmdr failed to render Mermaid diagram"
    if err ~= "" then
      msg = msg .. ":\n" .. err:gsub("\n", " "):sub(1, 300)
    elseif result and result.stdout then
      msg = msg .. ":\n" .. result.stdout:sub(1, 200)
    end
    vim.notify(msg, vim.log.levels.ERROR)
    return nil
  end
  local svg = result.stdout

  -- 2. rsvg-convert 把 SVG 轉成 PNG bytes
  if vim.fn.executable("rsvg-convert") ~= 1 then
    vim.notify(
      "In-memory Mermaid preview requires rsvg-convert (librsvg). "
      .. "Install it or set mermaid.cache = true in setup().",
      vim.log.levels.WARN
    )
    return nil
  end

  local rsvg_ok, rsvg_job = pcall(vim.system, {
    "rsvg-convert", "-f", "png",
  }, {
    stdin = svg,
    text = false, -- 必須 false 才能正確拿到 binary PNG
  })
  if not rsvg_ok or not rsvg_job then
    vim.notify("Failed to start rsvg-convert", vim.log.levels.ERROR)
    return nil
  end
  local rsvg_result = rsvg_job:wait()
  if not rsvg_result or rsvg_result.code ~= 0 or not rsvg_result.stdout or rsvg_result.stdout:sub(1, 8) ~= png_sig then
    local err = (rsvg_result and rsvg_result.stderr) or ""
    local msg = "Failed to convert Mermaid SVG to PNG"
    if err ~= "" then
      msg = msg .. ": " .. err:gsub("\n", " "):sub(1, 200)
    end
    vim.notify(msg, vim.log.levels.ERROR)
    return nil
  end

  local png = rsvg_result.stdout

  -- 寫入記憶體快取（帶張數上限與 FIFO 淘汰）
  local max = config.options.mermaid and config.options.mermaid.memory_cache_max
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

--- 有快取：渲染成檔案路徑（或回傳已存在的）
--- @param content string
--- @return string|nil path
local function render_to_cache(content)
  ensure_cache_dir()
  local hash = content_hash(content)
  local out_path = vim.fs.joinpath(cache_dir, hash .. ".png")

  -- 已有快取
  if vim.fn.filereadable(out_path) == 1 then
    if not notified_cache[out_path] then
      notified_cache[out_path] = true
      vim.notify("Mermaid diagram from cache: " .. out_path, vim.log.levels.INFO)
    end
    return out_path
  end

  -- 呼叫 mmdr 寫檔
  local result = vim.fn.system({
    "mmdr",
    "-e", "png",
    "-o", out_path,
  }, content)

  if vim.v.shell_error ~= 0 or vim.fn.filereadable(out_path) ~= 1 then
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

--- 根據內容渲染成預覽（供區塊或整檔使用）
--- @param content string
--- @return string|nil path, string|nil data
function M.render_content(content)
  local mermaid_opts = config.options.mermaid
  if not mermaid_opts or not mermaid_opts.enabled then return nil, nil end
  if vim.fn.executable("mmdr") ~= 1 then return nil, nil end
  if not content or content:match("^%s*$") then return nil, nil end

  if mermaid_opts.cache then
    local path = render_to_cache(content)
    return path, nil
  else
    local data = render_to_memory(content)
    return nil, data
  end
end

--- 如果目前游標在 mermaid 區塊內，回傳預覽結果
--- @return string|nil path, string|nil data
function M.get_preview()
  local content = M.extract_block()
  if not content then return nil, nil end
  return M.render_content(content)
end

-- 保留舊 API 名稱（只回傳 path，供其他可能的呼叫）
function M.get_image_path()
  local path, _ = M.get_preview()
  return path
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
