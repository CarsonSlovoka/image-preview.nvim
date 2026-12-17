--- 自動預覽：游標停留時顯示、離開時關閉
local api = vim.api
local core = require("image-preview.core")
local config = require("image-preview.config")

local M = {}

local auto_group = api.nvim_create_augroup("ImagePreviewAuto", { clear = true })
local current_auto_id = nil
local current_path = nil
local enabled = false

local image_exts = {
  png = true,
  jpg = true,
  jpeg = true,
  gif = true,
  webp = true,
  bmp = true,
  tiff = true,
  tif = true,
  svg = true, -- 需有 rsvg-convert 才會實際轉換；沒有時會在 core 跳過
  ico = true,
  avif = true,
  heic = true,
  heif = true,
}

local mermaid_exts = {
  mmd = true,
  mermaid = true,
}

--- 是否為常見圖片副檔名
--- @param path string
--- @return boolean
local function is_image(path)
  local ext = path:match("%.([^%.]+)$")
  return ext and image_exts[ext:lower()] or false
end

--- 是否為 Mermaid 來源檔（副檔名）
--- @param path string
--- @return boolean
local function is_mermaid_source(path)
  local ext = path:match("%.([^%.]+)$")
  return ext and mermaid_exts[ext:lower()] or false
end

--- 目前 buffer 是否為 Mermaid 來源（副檔名或 filetype）
--- @return boolean
local function is_current_mermaid_file()
  if vim.bo.filetype == "mermaid" then
    return true
  end
  local name = api.nvim_buf_get_name(0)
  return name ~= "" and is_mermaid_source(name)
end

--- Markdown 風格：![alt](path) 或 ![](path)
--- @return string|nil
local function get_markdown_path()
  local line = api.nvim_get_current_line()
  local col = vim.fn.col(".")
  -- 找所有 ![...](path)
  -- 捕獲順序：起始位置、路徑、結束位置
  for start_pos, path, end_pos in line:gmatch("()!%[.-%]%((.-)%)()") do
    if type(start_pos) == "number" and type(end_pos) == "number"
        and start_pos <= col and col <= end_pos then
      return path
    end
  end
  -- 也支援單純 (path) 作為後備
  for first, pair, after in line:gmatch("()(%b())()") do
    if type(first) == "number" and type(after) == "number"
        and first <= col and col < after then
      return pair:sub(2, -2)
    end
  end
end

--- 解析並正規化路徑（相對路徑、~）
--- @param raw string|nil
--- @return string|nil
local function normalize(raw)
  if not raw or raw == "" then return end
  raw = vim.trim(raw):gsub("^<(.*)>$", "%1")
  if raw:sub(1, 2) == "~/" then
    raw = vim.fs.joinpath(vim.fn.expand("~"), raw:sub(3))
  elseif raw:sub(1, 1) ~= "/" then
    local dir = vim.fs.dirname(api.nvim_buf_get_name(0))
    raw = vim.fs.joinpath(dir or vim.fn.getcwd(), raw)
  end
  if vim.fn.filereadable(raw) == 1 then
    return raw
  end
end

--- 啟動自動預覽
--- @param opts? table
---   opts.get_path? fun(): string|nil  自訂路徑取得函式（回傳原始路徑字串即可）
---   opts.filetypes? string[]           限制檔案類型（預設不限制）
---   opts.hold_event? string            停留事件（預設 CursorHold）
---   opts.leave_events? string[]        離開事件（預設 CursorMoved, CursorMovedI）
function M.enable(opts)
  opts = opts or {}
  local get_raw = opts.get_path or get_markdown_path
  local filetypes = opts.filetypes
  local hold = opts.hold_event or "CursorHold"
  local leave = opts.leave_events or { "CursorMoved", "CursorMovedI" }

  local function should_run()
    if not filetypes then return true end
    -- oil buffer 在啟用 oil_support 時一律允許
    if config.options.oil_support and vim.bo.filetype == "oil" then
      return true
    end
    -- Mermaid 來源檔（.mmd / .mermaid 或 filetype=mermaid）在 auto_file 開啟時允許
    local mermaid_opts = config.options.mermaid
    if mermaid_opts and mermaid_opts.enabled and mermaid_opts.auto_file ~= false
        and is_current_mermaid_file() then
      return true
    end
    return vim.tbl_contains(filetypes, vim.bo.filetype)
  end

  local function get_candidate()
    local mermaid_mod = require("image-preview.mermaid")
    local mermaid_opts = config.options.mermaid
    local auto_file = mermaid_opts and mermaid_opts.enabled and mermaid_opts.auto_file ~= false

    -- oil 優先（需 oil_support）
    if config.options.oil_support and vim.bo.filetype == "oil" then
      local oil_path = require("image-preview.oil").get_path()
      if not oil_path then return nil end

      if is_image(oil_path) then
        return oil_path
      end

      -- Mermaid 來源檔（.mmd / .mermaid）
      if auto_file and is_mermaid_source(oil_path) then
        local lines = vim.fn.readfile(oil_path)
        if lines and #lines > 0 then
          local content = table.concat(lines, "\n")
          local path, data = mermaid_mod.render_content(content)
          if path then return path end
          if data then
            local hash = tostring(#data) .. "_" .. data:sub(1, 16):gsub("%W", "_")
            return { data = data, key = "mermaid-file:" .. hash }
          end
        end
      end
      return nil
    end

    -- 一般路徑（Markdown ![]() 等）
    local raw = get_raw()
    if raw then
      local remote_opts = config.options.remote
      if remote_opts and remote_opts.enabled ~= false
          and type(raw) == "string" and raw:match("^https?://") then
        return { remote = raw }
      end
      return raw
    end

    -- 整份 Mermaid 來源檔（副檔名或 filetype=mermaid）
    if auto_file and is_current_mermaid_file() then
      local lines = api.nvim_buf_get_lines(0, 0, -1, false)
      local content = table.concat(lines, "\n")
      if content and not content:match("^%s*$") then
        local path, data = mermaid_mod.render_content(content)
        if path then return path end
        if data then
          local hash = tostring(#data) .. "_" .. data:sub(1, 16):gsub("%W", "_")
          return { data = data, key = "mermaid-file:" .. hash }
        end
      end
    end

    -- Mermaid 區塊（若啟用）
    if mermaid_opts and mermaid_opts.enabled then
      local path, data = mermaid_mod.get_preview()
      if path then
        return path
      end
      if data then
        -- 用內容雜湊當 key，避免重複顯示同一張
        local hash = tostring(#data) .. "_" .. data:sub(1, 16):gsub("%W", "_")
        return { data = data, key = "mermaid:" .. hash }
      end
    end

    -- SVG 程式碼區塊（若啟用）
    local svg_opts = config.options.svg
    if svg_opts and svg_opts.enabled ~= false then
      local svg_mod = require("image-preview.svg")
      local path, data = svg_mod.get_preview()
      if data then
        local hash = tostring(#data) .. "_" .. data:sub(1, 16):gsub("%W", "_")
        return { data = data, key = "svg:" .. hash }
      end
    end

    return nil
  end

  local function update()
    if not should_run() then
      if current_auto_id then
        core.close(current_auto_id)
        current_auto_id = nil
        current_path = nil
      end
      return
    end

    local raw = get_candidate()
    local path, data, key, remote_url
    if type(raw) == "string" then
      path = normalize(raw)
      -- oil 路徑已是絕對路徑，normalize 仍會做 filereadable 檢查
      if path and not is_image(path) then
        path = nil
      end
      key = path
    elseif type(raw) == "table" and raw.data then
      data = raw.data
      key = raw.key
    elseif type(raw) == "table" and raw.remote then
      remote_url = raw.remote
      key = "remote:" .. remote_url
    end

    if key == current_path then return end

    if current_auto_id then
      core.close(current_auto_id)
      current_auto_id = nil
    end
    current_path = key

    if path then
      current_auto_id = core.show(path)
    elseif data then
      current_auto_id = core.show_data(data)
    elseif remote_url then
      local remote_mod = require("image-preview.remote")
      remote_mod.fetch(remote_url, function(png)
        -- 使用者已移開游標
        if current_path ~= key then return end
        if png then
          current_auto_id = core.show_data(png)
        end
      end)
    end
  end

  api.nvim_create_autocmd(hold, {
    group = auto_group,
    callback = update,
  })
  api.nvim_create_autocmd(leave, {
    group = auto_group,
    callback = update,
  })

  enabled = true
end

--- 停用自動預覽
function M.disable()
  api.nvim_clear_autocmds({ group = auto_group })
  if current_auto_id then
    core.close(current_auto_id)
    current_auto_id = nil
    current_path = nil
  end
  enabled = false
end

--- 是否已啟用自動預覽
--- @return boolean
function M.is_enabled()
  return enabled
end

--- 切換自動預覽
--- @param opts? table 傳給 enable 的選項（僅在從停用切到啟用時使用）
function M.toggle(opts)
  if enabled then
    M.disable()
  else
    M.enable(opts)
  end
end

return M
