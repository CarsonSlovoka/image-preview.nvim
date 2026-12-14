--- image-preview.nvim
--- 在 Neovim 中預覽圖片。優先使用 Kitty Graphics Protocol (KGP) 進行終端內顯示，
--- 否則回退到外部工具（macOS Preview、swayimg、chafa 等）。
---
--- @module image-preview
local M = {}

local api, fn = vim.api, vim.fn

--- @class image-preview.Session
--- @field path string 圖片絕對路徑
--- @field job? vim.SystemObj ffmpeg 轉換工作
--- @field id? integer KGP 圖片 ID

--- @type image-preview.Session|nil
local active

--- @type boolean|nil KGP 支援狀態快取（nil 表示尚未探測）
local kgp_supported

local group = api.nvim_create_augroup('LocalImagePreview', { clear = true })

--- 顯示警告訊息
--- @param msg string
local function warn(msg)
  vim.notify(msg, vim.log.levels.WARN)
end

--- 取得目前游標下或視覺選取的圖片路徑（僅本機檔案）
--- Normal 模式支援同一行內的括號與巢狀括號。
--- @return string|nil 絕對路徑，失敗時回傳 nil 並發出警告
local function get_path()
  local mode, path = fn.mode()
  if mode == 'n' then
    local line, col = api.nvim_get_current_line(), fn.col('.')
    for first, pair, after in line:gmatch('()(%b())()') do
      if first <= col and col < after then
        path = pair:sub(2, -2)
        break
      end
    end
  else
    local kind = ({ s = 'v', S = 'V', ['\019'] = '\022' })[mode] or mode
    local lines = fn.getregion(fn.getpos('v'), fn.getpos('.'), {
      type = kind, exclusive = vim.o.selection == 'exclusive',
    })
    api.nvim_feedkeys('\027', 'nx', false)
    if #lines == 1 then path = lines[1] end
  end

  path = vim.trim(path or ''):gsub('^<(.*)>$', '%1')
  if path == '' then
    return
        warn('Move cursor inside (image path) or select a single-line path')
  end
  if path:sub(1, 2) == '~/' then
    path = vim.fs.joinpath(fn.expand('~'), path:sub(3))
  elseif path:sub(1, 1) ~= '/' then
    local dir = vim.fs.dirname(api.nvim_buf_get_name(0))
    path = vim.fs.joinpath(dir or fn.getcwd(), path)
  end
  if fn.filereadable(path) ~= 1 then
    return
        warn('Cannot read image: ' .. path)
  end
  return path
end

--- 使用外部程式預覽圖片
--- @param path string 圖片絕對路徑
local function external(path)
  local osname = vim.uv.os_uname().sysname
  local function launch(argv)
    local ok, job = pcall(fn.jobstart, argv, { detach = true })
    return ok and job > 0
  end
  if osname == 'Darwin' then
    if not launch({ 'open', '-a', 'Preview', path }) then warn('Failed to launch Preview') end
  elseif osname == 'Linux' then
    if fn.executable('swayimg') == 1 and launch({ 'swayimg', path }) then
      return
    end
    if fn.executable('chafa') == 1 and fn.exists(':Chafa') == 2 then
      api.nvim_cmd({ cmd = 'Chafa', args = { path }, magic = { file = false, bar = false } }, {})
    else
      warn('Please install swayimg, or install chafa and define :Chafa')
    end
  else
    warn('No external preview tool available for ' .. osname)
  end
end

--- 關閉目前的圖片預覽
function M.close()
  local s = active
  if not s then
    return
  end
  active = nil
  api.nvim_clear_autocmds({ group = group })
  if s.job then pcall(s.job.kill, s.job, 15) end
  if s.id then pcall(vim.ui.img.del, s.id) end
end

--- 回退到外部預覽並清理目前 session
--- @param s image-preview.Session
local function fallback(s)
  if active ~= s then
    return
  end
  M.close()
  external(s.path)
end

--- 根據 PNG IHDR 計算終端內置中顯示的位置與尺寸
--- 以字元格高度約為寬度的兩倍來估算。
--- @param data string PNG 二進位資料
--- @return table {row, col, width, height, zindex}
local function placement(data)
  local function uint32(i)
    local a, b, c, d = data:byte(i, i + 3)
    return ((a * 256 + b) * 256 + c) * 256 + d
  end
  local w, h = uint32(17), uint32(21)
  assert(w > 0 and h > 0)
  local cols, rows = vim.o.columns, math.max(1, vim.o.lines - vim.o.cmdheight)
  local scale = math.min(cols * 0.8 / w, rows * 0.8 * 2 / h)
  local width = math.max(1, math.floor(w * scale))
  local height = math.max(1, math.floor(h * scale / 2))
  return {
    row = 1 + math.floor((rows - height) / 2),
    col = 1 + math.floor((cols - width) / 2),
    width = width,
    height = height,
    zindex = 50,
  }
end

local png = '\137PNG\r\n\026\n'

--- 使用 vim.ui.img 顯示 PNG 資料
--- @param s image-preview.Session
--- @param data string|nil PNG 資料
local function display(s, data)
  if active ~= s then
    return
  end
  if not data or data:sub(1, 8) ~= png then
    return fallback(s)
  end
  local ok, id = pcall(function()
    return vim.ui.img.set(data, placement(data))
  end)
  if not ok or type(id) ~= 'number' then
    return fallback(s)
  end
  s.id = id
end

--- 載入並顯示圖片（PNG 直接讀取，其他格式透過 ffmpeg 轉換）
--- @param s image-preview.Session
local function load_image(s)
  if active ~= s then
    return
  end
  local ok, sig = pcall(fn.readblob, s.path, 0, 8)
  if ok and sig == png then
    local read, data = pcall(fn.readblob, s.path)
    return display(s, read and data)
  end
  if fn.executable('ffmpeg') ~= 1 then
    return fallback(s)
  end
  local started, job = pcall(vim.system, {
    'ffmpeg', '-v', 'error', '-nostdin',
    '-protocol_whitelist',
    'file,pipe',
    '-i', s.path,
    '-frames:v', '1',
    '-f', 'image2pipe',
    '-c:v', 'png',
    'pipe:1',
  }, { text = false }, vim.schedule_wrap(function(result)
    s.job = nil
    display(s, result.code == 0 and result.stdout)
  end))
  if not started then
    return fallback(s)
  end
  s.job = job
end

--- 探測終端機是否支援 Kitty Graphics Protocol
--- a=q 僅查詢能力，不會顯示測試圖片。忽略其他終端機回應。
--- @param s image-preview.Session
local function probe(s)
  local id = tostring(math.random(100000, 99999999))
  local listener
  local function finish(supported)
    if active ~= s or not listener then
      return
    end
    kgp_supported = supported
    api.nvim_del_autocmd(listener)
    listener = nil
    if supported then
      load_image(s)
    else
      fallback(s)
    end
  end
  listener = api.nvim_create_autocmd('TermResponse', {
    group = group,
    callback = function(ev)
      local reply, status = ev.data.sequence:match('^\027_Gi=(%d+)[^;]*;([A-Z]+)')
      if reply == id then vim.schedule(function() finish(status == 'OK') end) end
    end,
  })
  local query = '\027_Gi=' .. id .. ',s=1,v=1,a=q,t=d,f=24;AAAA\027\\'
  if not pcall(api.nvim_ui_send, query) then
    return finish(false)
  end
  vim.defer_fn(function() finish(false) end, 350)
end

--- 切換圖片預覽：若已開啟則關閉，否則預覽游標下或選取的圖片
function M.toggle()
  if active then
    return M.close()
  end
  local path = get_path()
  if not path then
    return
  end
  if fn.has('nvim-0.13') ~= 1 or not (vim.ui.img and vim.ui.img.set and vim.ui.img.del) then
    return external(path)
  end
  if kgp_supported == false then
    return external(path)
  end
  active = { path = path }
  api.nvim_create_autocmd({ 'BufLeave', 'WinLeave', 'VimResized', 'VimLeavePre' }, {
    group = group, callback = M.close,
  })
  if kgp_supported == true then
    load_image(active)
  else
    probe(active)
  end
end

return M
