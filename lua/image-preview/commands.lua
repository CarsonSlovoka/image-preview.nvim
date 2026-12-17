--- User commands and action menu for image-preview.nvim
local api = vim.api

local M = {}

--- @return boolean
local function auto_enabled()
  return require("image-preview.auto").is_enabled()
end

local function cache_counts()
  local mermaid = require("image-preview.mermaid")
  local svg = require("image-preview.svg")
  local remote = require("image-preview.remote")
  return {
    mermaid = mermaid.memory_cache_count(),
    svg = svg.memory_cache_count(),
    remote = remote.memory_cache_count(),
  }
end

local function clear_cache(kind)
  if kind == "mermaid" or kind == "all" then
    require("image-preview.mermaid").clear_memory_cache()
  end
  if kind == "svg" or kind == "all" then
    require("image-preview.svg").clear_memory_cache()
  end
  if kind == "remote" or kind == "all" then
    require("image-preview.remote").clear_memory_cache()
  end
end

local function notify_cache(kind)
  local counts = cache_counts()
  if kind == "all" then
    vim.notify(
      string.format(
        "Cache: mermaid=%d svg=%d remote=%d",
        counts.mermaid,
        counts.svg,
        counts.remote
      ),
      vim.log.levels.INFO
    )
  else
    vim.notify(string.format("%s cache: %d", kind, counts[kind] or 0), vim.log.levels.INFO)
  end
end

--- Open the action menu
function M.menu()
  local counts = cache_counts()
  local auto_state = auto_enabled() and "ON" or "OFF"

  local items = {
    {
      label = "Auto preview: " .. auto_state,
      action = "toggle_auto",
    },
    {
      label = string.format("Mermaid cache: %d (clear)", counts.mermaid),
      action = "clear",
      kind = "mermaid",
    },
    {
      label = string.format("SVG cache: %d (clear)", counts.svg),
      action = "clear",
      kind = "svg",
    },
    {
      label = string.format("Remote cache: %d (clear)", counts.remote),
      action = "clear",
      kind = "remote",
    },
    {
      label = "Checkhealth",
      action = "health",
    },
  }

  vim.ui.select(items, {
    prompt = "Image Preview",
    format_item = function(item)
      return item.label
    end,
  }, function(choice)
    if not choice then
      return
    end

    if choice.action == "toggle_auto" then
      local auto = require("image-preview.auto")
      auto.toggle()
      vim.notify(
        "Auto preview: " .. (auto.is_enabled() and "ON" or "OFF"),
        vim.log.levels.INFO
      )
    elseif choice.action == "clear" then
      clear_cache(choice.kind)
      local after = cache_counts()
      vim.notify(
        string.format("%s cache cleared (now %d)", choice.kind, after[choice.kind] or 0),
        vim.log.levels.INFO
      )
    elseif choice.action == "health" then
      vim.cmd("checkhealth image-preview")
    end
  end)
end

local function handle_auto(args)
  local sub = args[1]
  local auto = require("image-preview.auto")

  if sub == "enable" then
    auto.enable()
    vim.notify("Auto preview: ON", vim.log.levels.INFO)
  elseif sub == "disable" then
    auto.disable()
    vim.notify("Auto preview: OFF", vim.log.levels.INFO)
  elseif sub == "toggle" or sub == nil then
    auto.toggle()
    vim.notify(
      "Auto preview: " .. (auto.is_enabled() and "ON" or "OFF"),
      vim.log.levels.INFO
    )
  else
    vim.notify("Usage: ImagePreview auto [enable|disable|toggle]", vim.log.levels.WARN)
  end
end

local function handle_cache(args)
  local action = args[1]
  local kind = args[2] or "all"

  if kind ~= "mermaid" and kind ~= "svg" and kind ~= "remote" and kind ~= "all" then
    vim.notify(
      "Usage: ImagePreview cache [count|clear] [mermaid|svg|remote|all]",
      vim.log.levels.WARN
    )
    return
  end

  if action == "count" then
    notify_cache(kind)
  elseif action == "clear" then
    clear_cache(kind)
    notify_cache(kind)
  else
    vim.notify(
      "Usage: ImagePreview cache [count|clear] [mermaid|svg|remote|all]",
      vim.log.levels.WARN
    )
  end
end

local function run(args)
  local cmd = args[1]

  if cmd == "auto" then
    handle_auto({ args[2] })
  elseif cmd == "cache" then
    handle_cache({ args[2], args[3] })
  elseif cmd == "menu" then
    M.menu()
  else
    vim.notify(
      "Usage: ImagePreview [auto|cache|menu] ...",
      vim.log.levels.WARN
    )
  end
end

local function complete(arglead, cmdline, _)
  local parts = vim.split(cmdline, "%s+")
  -- parts[1] is "ImagePreview"
  local n = #parts

  if n == 2 then
    return vim.tbl_filter(function(s)
      return s:find(arglead, 1, true) == 1
    end, { "auto", "cache", "menu" })
  end

  if n == 3 then
    if parts[2] == "auto" then
      return vim.tbl_filter(function(s)
        return s:find(arglead, 1, true) == 1
      end, { "enable", "disable", "toggle" })
    elseif parts[2] == "cache" then
      return vim.tbl_filter(function(s)
        return s:find(arglead, 1, true) == 1
      end, { "count", "clear" })
    end
  end

  if n == 4 and parts[2] == "cache" then
    return vim.tbl_filter(function(s)
      return s:find(arglead, 1, true) == 1
    end, { "mermaid", "svg", "remote", "all" })
  end

  return {}
end

function M.setup()
  api.nvim_create_user_command("ImagePreview", function(opts)
    local args = vim.split(opts.args, "%s+")
    if args[1] == "" then
      args = {}
    end
    run(args)
  end, {
    nargs = "*",
    complete = complete,
    desc = "Image preview commands (auto / cache / menu)",
  })
end

M.setup()

return M
