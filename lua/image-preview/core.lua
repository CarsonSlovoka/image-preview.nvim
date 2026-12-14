--- 核心預覽邏輯：路徑解析、KGP、多圖 session 管理
local api, fn = vim.api, vim.fn
local config = require("image-preview.config")

local M = {}

--- @class image-preview.Session
--- @field id integer
--- @field path string
--- @field job? vim.SystemObj
--- @field img_id? integer KGP 圖片 ID
--- @field opts? table 使用者指定的位置/大小

--- @type table<integer, image-preview.Session>
local sessions = {}

--- @type integer
local next_id = 1

--- @type boolean|nil
local kgp_supported

local group = api.nvim_create_augroup("LocalImagePreview", { clear = true })

local png = "\137PNG\r\n\026\n"

--- 顯示警告
--- @param msg string
local function warn(msg)
  vim.notify(msg, vim.log.levels.WARN)
end

--- 取得路徑（支援一般 buffer、視覺選取、oil）
--- @return string|nil
local function get_path()
  if config.options.oil_support then
    local oil_path = require("image-preview.oil").get_path()
    if oil_path then
      return oil_path
    end
  end

  local mode, path = fn.mode()
  if mode == "n" then
    local line, col = api.nvim_get_current_line(), fn.col(".")
    for first, pair, after in line:gmatch("()(%b())()") do
      if first <= col and col < after then
        path = pair:sub(2, -2)
        break
      end
    end
  else
    local kind = ({ s = "v", S = "V", ["\019"] = "\022" })[mode] or mode
    local lines = fn.getregion(fn.getpos("v"), fn.getpos("."), {
      type = kind, exclusive = vim.o.selection == "exclusive",
    })
    api.nvim_feedkeys("\027", "nx", false)
    if #lines == 1 then path = lines[1] end
  end

  path = vim.trim(path or ""):gsub("^<(.*)>$", "%1")
  if path == "" then
    return warn("Move cursor inside (image path) or select a single-line path")
  end
  if path:sub(1, 2) == "~/" then
    path = vim.fs.joinpath(fn.expand("~"), path:sub(3))
  elseif path:sub(1, 1) ~= "/" then
    local dir = vim.fs.dirname(api.nvim_buf_get_name(0))
    path = vim.fs.joinpath(dir or fn.getcwd(), path)
  end
  if fn.filereadable(path) ~= 1 then
    return warn("Cannot read image: " .. path)
  end
  return path
end

--- 外部工具預覽
--- @param path string
local function external(path)
  local osname = vim.uv.os_uname().sysname
  local function launch(argv)
    local ok, job = pcall(fn.jobstart, argv, { detach = true })
    return ok and job > 0
  end
  if osname == "Darwin" then
    if not launch({ "open", "-a", "Preview", path }) then warn("Failed to launch Preview") end
  elseif osname == "Linux" then
    if fn.executable("swayimg") == 1 and launch({ "swayimg", path }) then
      return
    end
    if fn.executable("chafa") == 1 and fn.exists(":Chafa") == 2 then
      api.nvim_cmd({ cmd = "Chafa", args = { path }, magic = { file = false, bar = false } }, {})
    else
      warn("Please install swayimg, or install chafa and define :Chafa")
    end
  else
    warn("No external preview tool available for " .. osname)
  end
end

--- 計算預設置中位置與大小
--- @param data string
--- @param opts? table
--- @return table
local function compute_placement(data, opts)
  opts = opts or {}
  local function uint32(i)
    local a, b, c, d = data:byte(i, i + 3)
    return ((a * 256 + b) * 256 + c) * 256 + d
  end
  local w, h = uint32(17), uint32(21)
  if not (w > 0 and h > 0) then
    return { row = 1, col = 1, width = 20, height = 10, zindex = 50 }
  end

  local cols = vim.o.columns
  local rows = math.max(1, vim.o.lines - vim.o.cmdheight)
  local scale = math.min(cols * 0.8 / w, rows * 0.8 * 2 / h)
  local width = opts.width or math.max(1, math.floor(w * scale))
  local height = opts.height or math.max(1, math.floor(h * scale / 2))

  local row, col
  if opts.row and opts.col then
    row, col = opts.row, opts.col
  else
    -- 預設置中
    row = 1 + math.floor((rows - height) / 2)
    col = 1 + math.floor((cols - width) / 2)
  end

  return {
    row = row,
    col = col,
    width = width,
    height = height,
    zindex = 50,
  }
end

--- 關閉單一 session
--- @param s image-preview.Session
local function close_session(s)
  if s.job then pcall(s.job.kill, s.job, 15) end
  if s.img_id then pcall(vim.ui.img.del, s.img_id) end
  sessions[s.id] = nil
end

--- 關閉指定 id，或不傳則關閉全部
--- @param id? integer
function M.close(id)
  if id then
    local s = sessions[id]
    if s then close_session(s) end
  else
    for _, s in pairs(sessions) do
      close_session(s)
    end
  end
  if next(sessions) == nil then
    api.nvim_clear_autocmds({ group = group })
  end
end

--- 回退到外部並關閉該 session
--- @param s image-preview.Session
local function fallback(s)
  if not sessions[s.id] then return end
  close_session(s)
  external(s.path)
end

--- 顯示 PNG
--- @param s image-preview.Session
--- @param data string|nil
local function display(s, data)
  if not sessions[s.id] then return end
  if not data or data:sub(1, 8) ~= png then
    return fallback(s)
  end
  local place = compute_placement(data, s.opts)
  local ok, img_id = pcall(function()
    return vim.ui.img.set(data, place)
  end)
  if not ok or type(img_id) ~= "number" then
    return fallback(s)
  end
  s.img_id = img_id
end

--- 載入圖片
--- @param s image-preview.Session
local function load_image(s)
  if not sessions[s.id] then return end
  local ok, sig = pcall(fn.readblob, s.path, 0, 8)
  if ok and sig == png then
    local read, data = pcall(fn.readblob, s.path)
    return display(s, read and data)
  end
  if fn.executable("ffmpeg") ~= 1 then
    return fallback(s)
  end
  local started, job = pcall(vim.system, {
    "ffmpeg", "-v", "error", "-nostdin",
    "-protocol_whitelist", "file,pipe",
    "-i", s.path,
    "-frames:v", "1",
    "-f", "image2pipe",
    "-c:v", "png",
    "pipe:1",
  }, { text = false }, vim.schedule_wrap(function(result)
    s.job = nil
    display(s, result.code == 0 and result.stdout)
  end))
  if not started then
    return fallback(s)
  end
  s.job = job
end

--- 探測 KGP
--- @param s image-preview.Session
local function probe(s)
  local query_id = tostring(math.random(100000, 99999999))
  local listener
  local function finish(supported)
    if not sessions[s.id] or not listener then return end
    kgp_supported = supported
    api.nvim_del_autocmd(listener)
    listener = nil
    if supported then
      load_image(s)
    else
      fallback(s)
    end
  end
  listener = api.nvim_create_autocmd("TermResponse", {
    group = group,
    callback = function(ev)
      local reply, status = ev.data.sequence:match("^\027_Gi=(%d+)[^;]*;([A-Z]+)")
      if reply == query_id then vim.schedule(function() finish(status == "OK") end) end
    end,
  })
  local query = "\027_Gi=" .. query_id .. ",s=1,v=1,a=q,t=d,f=24;AAAA\027\\"
  if not pcall(api.nvim_ui_send, query) then
    return finish(false)
  end
  vim.defer_fn(function() finish(false) end, 350)
end

--- 顯示圖片（支援多張）
--- @param path string
--- @param opts? table {row, col, width, height}
--- @return integer|nil id
function M.show(path, opts)
  if not path or fn.filereadable(path) ~= 1 then
    warn("Cannot read image: " .. tostring(path))
    return
  end
  if fn.has("nvim-0.13") ~= 1 or not (vim.ui.img and vim.ui.img.set and vim.ui.img.del) then
    external(path)
    return
  end
  if kgp_supported == false then
    external(path)
    return
  end

  local id = next_id
  next_id = next_id + 1
  local s = { id = id, path = path, opts = opts or {} }
  sessions[id] = s

  -- 確保有自動關閉的 autocmd（只註冊一次）
  if vim.tbl_count(sessions) == 1 then
    api.nvim_create_autocmd({ "BufLeave", "WinLeave", "VimResized", "VimLeavePre" }, {
      group = group,
      callback = function() M.close() end,
    })
  end

  if kgp_supported == true then
    load_image(s)
  else
    probe(s)
  end
  return id
end

--- 是否有任何開啟中的預覽
--- @return boolean
function M.has_any()
  return next(sessions) ~= nil
end

--- 便利：取得目前路徑後顯示
--- @param opts? table
--- @return integer|nil
function M.show_under_cursor(opts)
  local path = get_path()
  if not path then return end
  return M.show(path, opts)
end

return M
