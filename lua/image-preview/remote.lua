--- 遠端圖片預覽（Markdown ![](https://...)）
--- 僅允許 http/https，阻擋 localhost / 私有 IP，非同步下載並快取 PNG。
---
local config = require("image-preview.config")

local M = {}

local png_sig = "\137PNG\r\n\026\n"

--- 記憶體快取：key = url, value = png bytes
local memory_cache = {}
--- FIFO 順序（最舊在前）
local memory_order = {}

--- 已通知過失敗的 URL（避免同一 URL 重複通知）
local notified = {}

--- 簡單 URL 雜湊（用於 key）
--- @param url string
--- @return string
local function url_key(url)
  return "remote:" .. url
end

--- 從 URL 取出 host
--- @param url string
--- @return string|nil
local function extract_host(url)
  return url:match("^https?://([^/:?#]+)")
end

--- 是否為明顯的本機或私有 IP / localhost
--- @param host string
--- @return boolean
local function is_blocked_host(host)
  host = host:lower()
  if host == "localhost" or host == "localhost.localdomain" then
    return true
  end
  if host == "127.0.0.1" or host == "::1" or host == "0.0.0.0" then
    return true
  end
  -- 字面私有 IP
  if host:match("^10%.") then return true end
  if host:match("^192%.168%.") then return true end
  if host:match("^172%.(1[6-9]|2[0-9]|3[0-1])%.") then return true end
  if host:match("^169%.254%.") then return true end
  if host:match("^fc00:") or host:match("^fd") then return true end
  return false
end

--- 嘗試解析並再檢查私有 IP（非阻塞，失敗則忽略）
--- @param host string
--- @param cb fun(blocked: boolean)
local function check_resolved(host, cb)
  if is_blocked_host(host) then
    return cb(true)
  end
  if not vim.uv or not vim.uv.getaddrinfo then
    return cb(false)
  end
  vim.uv.getaddrinfo(host, nil, { socktype = "stream" }, function(err, addrs)
    if err or not addrs then
      return vim.schedule(function() cb(false) end)
    end
    for _, a in ipairs(addrs) do
      if a.addr and is_blocked_host(a.addr) then
        return vim.schedule(function() cb(true) end)
      end
    end
    vim.schedule(function() cb(false) end)
  end)
end

--- 判斷下載內容是否為支援的圖片
--- @param data string
--- @return "png"|"jpeg"|"webp"|nil
local function detect_format(data)
  if not data or #data < 12 then return nil end
  if data:sub(1, 8) == png_sig then return "png" end
  if data:sub(1, 3) == "\255\216\255" then return "jpeg" end
  if data:sub(1, 4) == "RIFF" and data:sub(9, 12) == "WEBP" then return "webp" end
  return nil
end

--- 用 ffmpeg 把 jpeg/webp 轉成 PNG（非同步）
--- @param data string
--- @param cb fun(png: string|nil)
local function convert_to_png(data, cb)
  if vim.fn.executable("ffmpeg") ~= 1 then
    return cb(nil)
  end
  local ok, job = pcall(vim.system, {
    "ffmpeg", "-v", "error", "-nostdin",
    "-i", "pipe:0",
    "-frames:v", "1",
    "-f", "image2pipe",
    "-c:v", "png",
    "pipe:1",
  }, {
    stdin = data,
    text = false,
    timeout = 2000,
  }, vim.schedule_wrap(function(result)
    if result.code == 0 and result.stdout and result.stdout:sub(1, 8) == png_sig then
      cb(result.stdout)
    else
      cb(nil)
    end
  end))
  if not ok then
    cb(nil)
  end
end

--- 加入快取（含 FIFO 淘汰）
--- @param url string
--- @param png string
local function cache_put(url, png)
  local opts = config.options.remote or {}
  local max = opts.memory_cache_max
  if max == nil then max = 32 end

  if memory_cache[url] then
    -- 已存在，移到最新
    for i, u in ipairs(memory_order) do
      if u == url then
        table.remove(memory_order, i)
        break
      end
    end
  end
  memory_cache[url] = png
  table.insert(memory_order, url)

  if max > 0 and #memory_order > max then
    local oldest = table.remove(memory_order, 1)
    memory_cache[oldest] = nil
  end
end

--- 通知失敗（同一 URL 只通知一次）
--- @param url string
--- @param msg string
local function notify_fail(url, msg)
  if notified[url] then return end
  notified[url] = true
  vim.notify("Remote image failed: " .. msg .. "\n" .. url, vim.log.levels.WARN)
end

--- 取得或下載遠端圖片（回傳 PNG bytes）
--- @param url string
--- @param cb fun(png: string|nil, key: string)
function M.fetch(url, cb)
  local opts = config.options.remote or {}
  if opts.enabled == false then
    return cb(nil, url_key(url))
  end

  local key = url_key(url)

  -- 快取命中
  if memory_cache[url] then
    return cb(memory_cache[url], key)
  end

  -- 基本驗證
  if not url:match("^https?://") then
    notify_fail(url, "only http/https allowed")
    return cb(nil, key)
  end

  local host = extract_host(url)
  if not host then
    notify_fail(url, "invalid URL")
    return cb(nil, key)
  end

  check_resolved(host, function(blocked)
    if blocked then
      notify_fail(url, "blocked host (localhost / private IP)")
      return cb(nil, key)
    end

    if vim.fn.executable("curl") ~= 1 then
      notify_fail(url, "curl not found")
      return cb(nil, key)
    end

    local max_size = opts.max_size or (3 * 1024 * 1024)
    local timeout_ms = opts.timeout or 1500
    local timeout_s = math.max(1, math.ceil(timeout_ms / 1000))

    local args = {
      "curl",
      "-fsSL",
      "--max-redirs", "0",
      "--max-filesize", tostring(max_size),
      "--max-time", tostring(timeout_s),
      "--connect-timeout", tostring(timeout_s),
      "-A", "image-preview.nvim",
      url,
    }

    local ok, job = pcall(vim.system, args, {
      text = false,
      timeout = timeout_ms + 200,
    }, vim.schedule_wrap(function(result)
      if result.code ~= 0 or not result.stdout or #result.stdout == 0 then
        local reason = "download failed"
        if result.code == 28 or (result.stderr and result.stderr:match("timed out")) then
          reason = "timeout"
        elseif result.stderr and result.stderr:match("Maximum file size") then
          reason = "exceeds max size"
        end
        notify_fail(url, reason)
        return cb(nil, key)
      end

      local data = result.stdout
      local fmt = detect_format(data)
      if not fmt then
        notify_fail(url, "unsupported format (only png/jpeg/webp)")
        return cb(nil, key)
      end

      if fmt == "png" then
        cache_put(url, data)
        return cb(data, key)
      end

      -- jpeg / webp → png
      convert_to_png(data, function(png)
        if not png then
          notify_fail(url, "failed to convert to PNG (need ffmpeg)")
          return cb(nil, key)
        end
        cache_put(url, png)
        cb(png, key)
      end)
    end))

    if not ok then
      notify_fail(url, "failed to start curl")
      cb(nil, key)
    end
  end)
end

--- 目前快取張數
--- @return integer
function M.memory_cache_count()
  return #memory_order
end

--- 清空快取
function M.clear_memory_cache()
  memory_cache = {}
  memory_order = {}
  notified = {}
end

return M
