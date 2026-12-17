--- 核心預覽邏輯：路徑解析、KGP、多圖 session 管理
local api, fn = vim.api, vim.fn
local config = require("image-preview.config")

local M = {}

--- @class image-preview.Session
--- @field id integer
--- @field path? string
--- @field job? vim.SystemObj
--- @field img_id? integer KGP 圖片 ID
--- @field opts table 位置／大小選項
--- @field data? string 已載入的 PNG 資料（供動態更新用）
--- @field persistent? boolean 是否為持久圖片（不隨 buffer 切換關閉）
--- @field source? string 來源標記，例如 "clipboard"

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

--- 計算位置與大小（合併預設與呼叫者 opts）
--- @param data string
--- @param opts? table
--- @return table
local function compute_placement(data, opts)
  local cfg = config.options.default or {}
  opts = vim.tbl_extend("force", cfg, opts or {})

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
  if type(opts.placement) == "function" then
    local p = opts.placement(w, h, cols, rows)
    return {
      row = p.row or 1,
      col = p.col or 1,
      width = p.width or width,
      height = p.height or height,
      zindex = 50,
    }
  end

  if opts.row and opts.col then
    row, col = opts.row, opts.col
  else
    local place = opts.placement or "center"
    if place == "top" then
      row, col = 1, math.floor((cols - width) / 2) + 1
    elseif place == "bottom" then
      row, col = rows - height + 1, math.floor((cols - width) / 2) + 1
    elseif place == "top-left" then
      row, col = 1, 1
    elseif place == "top-right" then
      row, col = 1, cols - width + 1
    elseif place == "bottom-left" then
      row, col = rows - height + 1, 1
    elseif place == "bottom-right" then
      row, col = rows - height + 1, cols - width + 1
    else -- center
      row = 1 + math.floor((rows - height) / 2)
      col = 1 + math.floor((cols - width) / 2)
    end
  end

  return {
    row = math.max(1, row),
    col = math.max(1, col),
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
  if s.path then
    external(s.path)
  end
end

--- 確保自動關閉 autocmd 已註冊（僅在第一個 session 時）
local function ensure_autocmd()
  if vim.tbl_count(sessions) ~= 1 then return end
  api.nvim_create_autocmd({ "BufLeave", "WinLeave", "VimResized", "VimLeavePre" }, {
    group = group,
    callback = function(ev)
      if ev.event == "VimLeavePre" then
        M.close()
        return
      end
      -- 只關閉非持久的 session
      local to_close = {}
      for id, s in pairs(sessions) do
        if not s.persistent then
          to_close[#to_close + 1] = id
        end
      end
      for _, id in ipairs(to_close) do
        local s = sessions[id]
        if s then close_session(s) end
      end
      if next(sessions) == nil then
        api.nvim_clear_autocmds({ group = group })
      end
    end,
  })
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
  s.data = data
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

  local ext = s.path:match("%.([^%.]+)$")
  ext = ext and ext:lower()

  -- SVG：優先使用 rsvg-convert；沒有則跳過（避免 ffmpeg 卡住）
  if ext == "svg" then
    if fn.executable("rsvg-convert") ~= 1 then
      warn("SVG preview requires rsvg-convert (brew install librsvg). Skipping.")
      return fallback(s)
    end

    -- 有 xmllint 時先做快速驗證，擋掉明顯格式錯誤的 SVG
    if fn.executable("xmllint") == 1 then
      local ok, check = pcall(vim.system, { "xmllint", "--noout", s.path }, { text = true })
      if ok and check then
        local finished = check:wait(1000)
        if finished then
          local result = check:wait(0)
          if result and result.code ~= 0 then
            local msg = "Invalid SVG (xmllint)"
            if result.stderr and result.stderr ~= "" then
              msg = msg .. ": " .. result.stderr:gsub("\n", " "):sub(1, 200)
            end
            warn(msg)
            -- return fallback(s) -- 已經有問題了, fallback 也不會有好結果
            return
          end
        else
          -- xmllint 自己超時，直接跳過
          warn("xmllint timed out while validating SVG. Skipping.")
          return fallback(s)
        end
      end
    end

    local started, job = pcall(vim.system, {
      "rsvg-convert",
      "-f", "png",
      s.path,
    }, {
      text = false,
      timeout = 1500, -- 沒有 xmllint 或通過驗證但仍卡住時的保險
    }, vim.schedule_wrap(function(result)
      s.job = nil
      if not sessions[s.id] then return end
      if result.code == 0 and result.stdout and result.stdout:sub(1, 8) == png then
        display(s, result.stdout)
      else
        local msg = "Failed to convert SVG"
        if result.code == 124 or (result.stderr and result.stderr:match("timeout")) then
          msg = "SVG conversion timed out (possibly malformed SVG)"
        elseif result.stderr and result.stderr ~= "" then
          msg = msg .. ": " .. result.stderr:gsub("\n", " ")
        end
        warn(msg)
        -- fallback(s) -- 理論上會過，不然fallback也不會有好結果
        return
      end
    end))
    if not started then
      return fallback(s)
    end
    s.job = job
    return
  end

  -- 其他非 PNG：用 ffmpeg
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
  -- 合併預設
  local merged = vim.tbl_extend("force", config.options.default or {}, opts or {})
  local s = { id = id, path = path, opts = merged }
  sessions[id] = s

  ensure_autocmd()

  if kgp_supported == true then
    load_image(s)
  else
    probe(s)
  end
  return id
end

--- 從記憶體中的 PNG 資料顯示圖片（供剪貼簿等使用）
--- @param data string PNG 位元組
--- @param opts? table {row?, col?, width?, height?, persistent?, source?}
--- @return integer|nil id
function M.show_data(data, opts)
  if not data or data:sub(1, 8) ~= png then
    warn("Invalid PNG data")
    return
  end
  if fn.has("nvim-0.13") ~= 1 or not (vim.ui.img and vim.ui.img.set and vim.ui.img.del) then
    warn("vim.ui.img not available (need Neovim 0.13+)")
    return
  end
  if kgp_supported == false then
    warn("Kitty Graphics Protocol not supported")
    return
  end

  local id = next_id
  next_id = next_id + 1
  local merged = vim.tbl_extend("force", config.options.default or {}, opts or {})
  local s = {
    id = id,
    path = nil,
    opts = merged,
    data = data,
    persistent = opts and opts.persistent or false,
    source = opts and opts.source,
  }
  sessions[id] = s

  ensure_autocmd()

  local function do_display()
    if not sessions[s.id] then return end
    display(s, data)
  end

  if kgp_supported == true then
    do_display()
  else
    -- 複用 probe 邏輯，成功後直接顯示（不走 load_image）
    local query_id = tostring(math.random(100000, 99999999))
    local listener
    local function finish(supported)
      if not sessions[s.id] or not listener then return end
      kgp_supported = supported
      api.nvim_del_autocmd(listener)
      listener = nil
      if supported then
        do_display()
      else
        close_session(s)
        warn("Kitty Graphics Protocol not supported")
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
  return id
end

--- 關閉指定來源的圖片（不指定 id 則關閉該來源全部）
--- @param source string
--- @param id? integer
function M.close_by_source(source, id)
  if id then
    local s = sessions[id]
    if s and s.source == source then
      close_session(s)
    end
  else
    local to_close = {}
    for sid, s in pairs(sessions) do
      if s.source == source then
        to_close[#to_close + 1] = sid
      end
    end
    for _, sid in ipairs(to_close) do
      local s = sessions[sid]
      if s then close_session(s) end
    end
  end
  if next(sessions) == nil then
    api.nvim_clear_autocmds({ group = group })
  end
end

--- 動態更新已顯示圖片的位置或大小
--- @param id? integer 指定 id 則只更新該張；nil 則更新全部目前顯示的，並同步更新預設設定（影響之後的 toggle / 自動預覽）
--- @param opts table {row?, col?, width?, height?, placement?}
--- @param silent? boolean 若為 true 則不顯示通知（供互動調整模式使用）
function M.update(id, opts, silent)
  local function apply(s)
    s.opts = vim.tbl_extend("force", s.opts or {}, opts or {})
    if not s.data then return end
    if s.img_id then
      pcall(vim.ui.img.del, s.img_id)
      s.img_id = nil
    end
    display(s, s.data)
  end

  if id then
    local s = sessions[id]
    if s then apply(s) end
  else
    -- 同步更新預設，讓之後透過 toggle 或 autocmd 顯示的圖片也套用
    config.options.default = vim.tbl_extend("force", config.options.default or {}, opts or {})

    -- 先收集，避免迭代中修改 sessions 導致只處理到部分項目
    local list = {}
    for _, s in pairs(sessions) do
      table.insert(list, s)
    end
    for _, s in ipairs(list) do
      apply(s)
    end
    if not silent then
      vim.notify(
        string.format("Defaults updated; applied to %d current image(s)", #list),
        vim.log.levels.INFO
      )
    end
  end
end

--- 取得目前任一張圖片的已解析位置與大小（供互動調整使用）
--- @param id? integer 指定 id 則只取該張；否則取第一張有資料的
--- @return table|nil {row, col, width, height}
function M.get_resolved_placement(id)
  if id then
    local s = sessions[id]
    if s and s.data then
      return compute_placement(s.data, s.opts)
    end
    return nil
  end
  for _, s in pairs(sessions) do
    if s.data then
      return compute_placement(s.data, s.opts)
    end
  end
  return nil
end

--- 列出目前開啟且有資料的 session（供選擇器使用）
--- @return table[] {id, source, path, row, col, width, height}
function M.list_sessions()
  local list = {}
  for id, s in pairs(sessions) do
    if s.data then
      local place = compute_placement(s.data, s.opts)
      table.insert(list, {
        id = id,
        source = s.source or (s.path and "file" or "unknown"),
        path = s.path,
        row = place.row,
        col = place.col,
        width = place.width,
        height = place.height,
      })
    end
  end
  table.sort(list, function(a, b) return a.id < b.id end)
  return list
end

--- 將預設與所有目前 session 還原到指定 opts（供調整模式取消使用）
--- @param opts table
function M.restore_defaults(opts)
  config.options.default = vim.deepcopy(opts or {})
  for _, s in pairs(sessions) do
    s.opts = vim.deepcopy(opts or {})
    if s.data then
      if s.img_id then
        pcall(vim.ui.img.del, s.img_id)
        s.img_id = nil
      end
      display(s, s.data)
    end
  end
end

--- 將單一 session 的 opts 完全取代並重新顯示（供個別調整使用）
--- @param id integer
--- @param opts table
function M.restore_session(id, opts)
  local s = sessions[id]
  if not s then return end
  s.opts = vim.deepcopy(opts or {})
  if s.data then
    if s.img_id then
      pcall(vim.ui.img.del, s.img_id)
      s.img_id = nil
    end
    display(s, s.data)
  end
end

--- 取得單一 session 目前的 opts 副本（供取消還原）
--- @param id integer
--- @return table|nil
function M.get_session_opts(id)
  local s = sessions[id]
  if not s then return nil end
  return vim.deepcopy(s.opts or {})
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
