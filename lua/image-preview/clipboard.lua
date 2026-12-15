--- 剪貼簿圖片預覽（OSC 5522 + vim.ui.img）
--- ghostty 1.4.0 有開始支持OSC 5522: https://ghostty.org/docs/install/release-notes/1-4-0?pubDate=20261102&utm_source=chatgpt.com
--- https://sw.kovidgoyal.net/kitty/clipboard/
--- OSC 5522 (Operating System Command 5522): 它是傳統 OSC 52 協定的現代化擴充版，讓終端機內的應用程式（包含透過 SSH 連線的遠端程式）能夠安全地讀寫圖片、HTML 富文本等任意格式的剪貼簿資料
---
---
--- 主要做法:
-- local mime = vim.base64.encode("image/png")
-- vim.api.nvim_ui_send( "\027]5522;type=read;" .. mime .. "\027\\") -- 此會觸發終端機的 TermResponse 事件
---
--- 顯示的圖片為 persistent，不會隨 buffer 切換關閉
local api = vim.api
local core = require("image-preview.core")

local mime = vim.base64.encode("image/png")
local timeout_ms = 15000
local max_bytes = 32 * 1024 * 1024

local pending

local function warn(msg)
  vim.notify(msg, vim.log.levels.WARN, { title = "ClipboardImage" })
end

local function cancel()
  local req = pending
  pending = nil
  if not req then return end
  if req.event then pcall(api.nvim_del_autocmd, req.event) end
  if req.timer and not req.timer:is_closing() then
    req.timer:stop()
    req.timer:close()
  end
  req.chunks = nil
end

--- @param opts? table {row?, col?, width?, height?}
local function read_and_show(opts)
  if pending then
    return warn("正在讀取剪貼簿，請稍候")
  end
  if not (vim.ui.img and vim.ui.img.set) then
    return warn("需要支援 vim.ui.img.set() 的 Neovim 0.13+")
  end

  local req = { id = "nvim" .. string.format("%.0f", vim.uv.hrtime()), chunks = {}, size = 0 }
  pending = req

  local function finish(err)
    if pending ~= req or req.done then return end
    req.done = true
    vim.schedule(function()
      if pending ~= req then return end
      local chunks = req.chunks
      cancel()
      if err then return warn(err) end
      local data = table.concat(chunks)
      if #data == 0 then
        -- 如果剪貼的工具是用flameshot v1.4.0 它有bug, 會不完整, 升到v1.5.0可以解決: https://github.com/flameshot-org/flameshot/pull/4985?utm_source=chatgpt.com
        return warn("剪貼簿未提供 image/png，請試試直接複製螢幕截圖")
      end
      -- 交給 core 建立 persistent session
      local show_opts = vim.tbl_extend("force", {
        persistent = true,
        source = "clipboard",
      }, opts or {})
      local id = core.show_data(data, show_opts)
      if id then
        vim.notify("Clipboard image shown (id=" .. id .. ")", vim.log.levels.INFO, { title = "ClipboardImage" })
      end
    end)
  end

  req.event = api.nvim_create_autocmd("TermResponse", {
    callback = function(ev)
      --  此事件在終端機有收到回應，都會觸發. nvim_ui_send 只是向系統要了資料，所以系統回過來的時候，使用此事件可以來攔截

      -- ev.data.sequence 是真實終端機回傳的資料. 回傳給 Neovim 的控制序列
      -- ❗ 請求可能拆成多次來發送
      if pending ~= req or req.done then
        return
      end
      local seq = ev.data.sequence
      if seq:sub(1, 7) ~= "\027]5522;" then return end
      local meta, payload = seq:sub(8):gsub("\027\\$", ""):gsub("\007$", ""):match("^([^;]*);?(.*)$")
      local fields = {}
      for k, v in meta:gmatch("([%w_]+)=([^:]+)") do fields[k] = v end
      if fields.type ~= "read" or
          fields.id ~= req.id then -- 也加入id的判斷，避免誤收了其它訊息發出來的請求
        return
      end

      local status = fields.status
      if status == "OK" then
        req.started = true
      elseif status == "DATA" then
        if not req.started or fields.mime ~= mime then return end
        local ok, data = pcall(vim.base64.decode, payload)
        if not ok or type(data) ~= "string" then return finish("Base64 解碼失敗") end
        req.size = req.size + #data
        if req.size > max_bytes then return finish("圖片超過 32 MiB 的預覽限制") end
        req.chunks[#req.chunks + 1] = data
      elseif status == "DONE" then
        finish()
      elseif status == "EPERM" then
        finish("終端機或系統拒絕讀取剪貼簿")
      elseif status == "EBUSY" then
        finish("剪貼簿忙碌中，請稍後重試")
      else
        finish("終端機無法讀取剪貼簿，回應為 " .. tostring(status))
      end
    end,
  })

  -- 建一個timer, 如果成功後會cancel
  req.timer = vim.defer_fn(function()
    finish("讀取逾時，請檢查終端機的 OSC 5522 支援與讀取權限，或先離開 tmux 測試")
  end, timeout_ms)

  local ok, err = pcall(
  -- nvim_ui_send 它負責將資料傳送給支援終端機輸出的 UI,
  -- 5522為協議名(這個可用來操作剪貼簿),
  -- type=read (表示操作行為為讀取)
  -- mime來曉得解碼後的格式 (image/png, 也可以是: text/plain, text/html, image/tiff, image/jpeg, ...)
  -- 送出之後，電腦就會主動和終端機做溝通. Term
    api.nvim_ui_send, "\027]5522;type=read:id=" .. req.id .. ";" .. mime .. "\027\\")
  if not ok then finish(tostring(err)) end
end

local function setup_commands()
  api.nvim_create_user_command("ClipboardImage", function(cmd)
    local args = cmd.fargs
    local opts = {}
    if #args >= 4 then
      opts.row = tonumber(args[1])
      opts.col = tonumber(args[2])
      opts.width = tonumber(args[3])
      opts.height = tonumber(args[4])
    elseif #args > 0 then
      return warn("用法：:ClipboardImage [row col width height]")
    end
    read_and_show(opts)
  end, {
    nargs = "*",
    desc = "從剪貼簿顯示圖片（persistent，可選 row col width height）",
  })

  api.nvim_create_user_command("ClipboardImageClose", function(cmd)
    if cmd.args ~= "" then
      local id = tonumber(cmd.args)
      if not id then
        return warn("用法：:ClipboardImageClose [id]")
      end
      core.close_by_source("clipboard", id)
    else
      core.close_by_source("clipboard")
    end
  end, {
    nargs = "?",
    desc = "關閉剪貼簿圖片（不指定 id 則關閉全部）",
  })
end

setup_commands()

return {
  show = read_and_show,
}
