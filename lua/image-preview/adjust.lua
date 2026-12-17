--- 互動式圖片位置／大小調整模式
--- 提供類似 ccc.nvim 的即時按鍵調整體驗（輕量版，無浮動視窗）

local api, fn = vim.api, vim.fn
local core = require("image-preview.core")
local config = require("image-preview.config")

local M = {}

local placements = {
  "center",
  "top",
  "bottom",
  "top-left",
  "top-right",
  "bottom-left",
  "bottom-right",
}

--- 顯示目前狀態（命令列）
--- @param opts table
--- @param msg? string
local function show_status(opts, msg)
  local parts = {
    string.format("row:%d", opts.row or 0),
    string.format("col:%d", opts.col or 0),
    string.format("w:%d", opts.width or 0),
    string.format("h:%d", opts.height or 0),
  }
  if opts.placement then
    table.insert(parts, 1, "place:" .. opts.placement)
  end
  local status = table.concat(parts, "  ")
  local hint = msg or "h/l←→ move  j/k↑↓ move  +/= w+  - w-  ] h+  [ h-  p place  <CR> ok  q/<Esc> cancel"
  api.nvim_echo({
    { "ImagePreviewAdjust: ", "ModeMsg" },
    { status,                 "Title" },
    { "  |  ",                "Comment" },
    { hint,                   "Comment" },
  }, false, {})
end

--- 進入互動調整模式
function M.start()
  if not core.has_any() then
    vim.notify("No image is currently open. Open a preview first.", vim.log.levels.WARN)
    return
  end

  local resolved = core.get_resolved_placement()
  if not resolved then
    vim.notify("Cannot resolve current placement.", vim.log.levels.WARN)
    return
  end

  -- 快照目前預設，供取消時還原
  local snapshot = vim.deepcopy(config.options.default or {})

  -- 工作中的絕對座標（從目前解析值開始）
  local current = {
    row = resolved.row,
    col = resolved.col,
    width = resolved.width,
    height = resolved.height,
  }

  local place_idx = 1
  for i, p in ipairs(placements) do
    if p == (snapshot.placement or "center") then
      place_idx = i
      break
    end
  end

  local function apply()
    -- 使用絕對座標，完全取代目前 opts（避免舊的 placement 殘留）
    local opts = {
      row = current.row,
      col = current.col,
      width = current.width,
      height = current.height,
    }
    core.restore_defaults(opts)
  end

  local function clamp()
    local cols = vim.o.columns
    local rows = math.max(1, vim.o.lines - vim.o.cmdheight)
    current.width = math.max(1, math.min(current.width, cols))
    current.height = math.max(1, math.min(current.height, rows))
    current.row = math.max(1, math.min(current.row, rows - current.height + 1))
    current.col = math.max(1, math.min(current.col, cols - current.width + 1))
  end

  -- 初始套用一次，確保狀態一致
  apply()
  show_status(current)

  local cancelled = false

  while true do
    local key = fn.getcharstr()

    if key == "\r" or key == "\n" then
      -- 確認
      break
    elseif key == "q" or key == "\27" then
      -- 取消：還原快照
      cancelled = true
      core.restore_defaults(snapshot)
      break
    elseif key == "h" or key == "\27[D" then -- left
      current.col = current.col - 1
    elseif key == "l" or key == "\27[C" then -- right
      current.col = current.col + 1
    elseif key == "k" or key == "\27[A" then -- up
      current.row = current.row - 1
    elseif key == "j" or key == "\27[B" then -- down
      current.row = current.row + 1
    elseif key == "+" or key == "=" then
      current.width = current.width + 2
    elseif key == "-" or key == "_" then
      current.width = current.width - 2
    elseif key == "]" or key == ">" then
      current.height = current.height + 1
    elseif key == "[" or key == "<" then
      current.height = current.height - 1
    elseif key == "p" then
      place_idx = place_idx % #placements + 1
      local place = placements[place_idx]
      -- 用 placement 預設位置套用（不帶 row/col），再重新解析成絕對座標
      core.restore_defaults({
        placement = place,
        width = current.width,
        height = current.height,
      })
      local new_resolved = core.get_resolved_placement()
      if new_resolved then
        current.row = new_resolved.row
        current.col = new_resolved.col
        current.width = new_resolved.width
        current.height = new_resolved.height
      end
      current.placement = place -- 僅供顯示
    else
      -- 忽略其他按鍵
      goto continue
    end

    if key ~= "p" then
      current.placement = nil
    end
    clamp()
    apply()

    ::continue::
    show_status(current)
    vim.cmd("redraw")
  end

  if cancelled then
    vim.notify("ImagePreviewAdjust cancelled", vim.log.levels.INFO)
  else
    -- 最終確認：再套用一次（這次會通知）
    local final_opts = {
      row = current.row,
      col = current.col,
      width = current.width,
      height = current.height,
    }
    core.update(nil, final_opts)
    vim.notify("ImagePreviewAdjust confirmed", vim.log.levels.INFO)
  end

  -- 清掉命令列提示
  api.nvim_echo({ { "" } }, false, {})
  vim.cmd("redraw")
end

--- 註冊指令
local function setup_commands()
  api.nvim_create_user_command("ImagePreviewAdjust", function()
    M.start()
  end, {
    desc = "Interactively adjust image preview position and size",
  })
end

setup_commands()

return M
