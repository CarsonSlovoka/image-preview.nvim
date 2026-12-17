--- 互動式圖片位置／大小調整模式
--- 提供類似 ccc.nvim 的即時按鍵調整體驗（輕量版，無浮動視窗）
--- 多張圖片時會先用 vim.ui.select 選擇目標（All 或特定 id）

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
--- @param target_label string
--- @param msg? string
local function show_status(opts, target_label, msg)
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
    { "ImagePreviewAdjust [" .. target_label .. "]: ", "ModeMsg" },
    { status,                                          "Title" },
    { "  |  ",                                         "Comment" },
    { hint,                                            "Comment" },
  }, false, {})
end

--- 實際進入按鍵調整迴圈
--- @param target_id? integer nil 表示 All
local function run_adjust(target_id)
  local target_label = target_id and ("id=" .. target_id) or "all"

  local resolved = core.get_resolved_placement(target_id)
  if not resolved then
    vim.notify("Cannot resolve current placement for " .. target_label, vim.log.levels.WARN)
    return
  end

  -- 快照：All 時存預設；個別時存該 session 的 opts
  local snapshot
  if target_id then
    snapshot = core.get_session_opts(target_id)
  else
    snapshot = vim.deepcopy(config.options.default or {})
  end

  local current = {
    row = resolved.row,
    col = resolved.col,
    width = resolved.width,
    height = resolved.height,
  }

  local place_idx = 1
  local initial_place = (snapshot and snapshot.placement) or "center"
  for i, p in ipairs(placements) do
    if p == initial_place then
      place_idx = i
      break
    end
  end

  local function apply_absolute()
    local opts = {
      row = current.row,
      col = current.col,
      width = current.width,
      height = current.height,
    }
    if target_id then
      core.restore_session(target_id, opts)
    else
      core.restore_defaults(opts)
    end
  end

  local function apply_placement(place)
    local opts = {
      placement = place,
      width = current.width,
      height = current.height,
    }
    if target_id then
      core.restore_session(target_id, opts)
    else
      core.restore_defaults(opts)
    end
    local new_resolved = core.get_resolved_placement(target_id)
    if new_resolved then
      current.row = new_resolved.row
      current.col = new_resolved.col
      current.width = new_resolved.width
      current.height = new_resolved.height
    end
  end

  local function clamp()
    local cols = vim.o.columns
    local rows = math.max(1, vim.o.lines - vim.o.cmdheight)
    current.width = math.max(1, math.min(current.width, cols))
    current.height = math.max(1, math.min(current.height, rows))
    current.row = math.max(1, math.min(current.row, rows - current.height + 1))
    current.col = math.max(1, math.min(current.col, cols - current.width + 1))
  end

  -- 初始套用
  apply_absolute()
  show_status(current, target_label)

  local cancelled = false

  while true do
    local key = fn.getcharstr()

    if key == "\r" or key == "\n" then
      break
    elseif key == "q" or key == "\27" then
      cancelled = true
      if target_id then
        core.restore_session(target_id, snapshot)
      else
        core.restore_defaults(snapshot)
      end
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
      apply_placement(place)
      current.placement = place
    else
      -- 忽略其他按鍵
      goto continue
    end

    if key ~= "p" then
      current.placement = nil
    end
    clamp()
    apply_absolute()

    ::continue::
    show_status(current, target_label)
    vim.cmd("redraw")
  end

  if cancelled then
    vim.notify("ImagePreviewAdjust cancelled (" .. target_label .. ")", vim.log.levels.INFO)
  else
    local final_opts = {
      row = current.row,
      col = current.col,
      width = current.width,
      height = current.height,
    }
    if target_id then
      core.update(target_id, final_opts, true)
      vim.notify("Adjusted id=" .. target_id, vim.log.levels.INFO)
    else
      core.update(nil, final_opts)
    end
  end

  -- 清掉命令列提示
  api.nvim_echo({ { "" } }, false, {})
  vim.cmd("redraw")
end

--- 進入互動調整模式（多張時先選擇目標）
function M.start()
  local sessions = core.list_sessions()
  if #sessions == 0 then
    vim.notify("No image is currently open. Open a preview first.", vim.log.levels.WARN)
    return
  end

  -- 只有一張：直接當 All
  if #sessions == 1 then
    run_adjust(nil)
    return
  end

  -- 多張：vim.ui.select
  local items = {
    { label = "All (update defaults)", target = nil },
  }
  for _, s in ipairs(sessions) do
    local src = s.source
    if s.path then
      src = src .. " " .. vim.fn.fnamemodify(s.path, ":t")
    end
    local label = string.format(
      "id=%d  %s  r:%d c:%d w:%d h:%d",
      s.id, src, s.row, s.col, s.width, s.height
    )
    table.insert(items, { label = label, target = s.id })
  end

  vim.ui.select(items, {
    prompt = "Select image to adjust:",
    format_item = function(item)
      return item.label
    end,
  }, function(choice)
    if not choice then
      vim.notify("ImagePreviewAdjust cancelled", vim.log.levels.INFO)
      return
    end
    -- 延遲一點再進入 getchar 迴圈，避免和 select 的按鍵衝突
    vim.schedule(function()
      run_adjust(choice.target)
    end)
  end)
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
