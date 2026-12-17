--- Health checks for image-preview.nvim
--- Run with `:checkhealth image-preview`
local M = {}

--- @return nil
function M.check()
  local config = require("image-preview.config")

  vim.health.start("image-preview.nvim")

  -- Neovim version
  if vim.fn.has("nvim-0.13") == 1 then
    vim.health.ok("Neovim >= 0.13 (recommended, vim.ui.img available)")
  elseif vim.fn.has("nvim-0.10") == 1 then
    vim.health.warn(
      "Neovim >= 0.10 but < 0.13",
      { "Upgrade to Neovim 0.13+ for in-terminal image display via vim.ui.img" }
    )
  else
    vim.health.error("Neovim < 0.10", { "This plugin requires Neovim 0.10+" })
  end

  -- vim.ui.img API
  if vim.ui.img and type(vim.ui.img.set) == "function" and type(vim.ui.img.del) == "function" then
    vim.health.ok("vim.ui.img API available")
  else
    vim.health.warn(
      "vim.ui.img not available",
      { "In-terminal display will fall back to external tools" }
    )
  end

  vim.health.info("Kitty Graphics Protocol (KGP) support is probed at runtime on the first preview attempt")

  -- ffmpeg (for non-PNG)
  if vim.fn.executable("ffmpeg") == 1 then
    vim.health.ok("ffmpeg found (used to convert non-PNG images)")
  else
    vim.health.warn(
      "ffmpeg not found",
      { "Install ffmpeg to preview non-PNG formats (JPEG, WebP, etc.)" }
    )
  end

  -- rsvg-convert (for SVG)
  if vim.fn.executable("rsvg-convert") == 1 then
    vim.health.ok("rsvg-convert found (SVG file and ```svg block preview enabled)")
  else
    vim.health.info(
      "rsvg-convert not found",
      { "SVG files and ```svg code blocks will be skipped. Install with: brew install librsvg" }
    )
  end

  -- xmllint (optional SVG validation)
  if vim.fn.executable("xmllint") == 1 then
    vim.health.ok("xmllint found (will pre-validate SVG before conversion)")
  else
    vim.health.info("xmllint not found (malformed SVG will rely on rsvg-convert timeout)")
  end

  -- External fallback tools
  local osname = vim.uv.os_uname().sysname
  vim.health.start("External fallback tools (" .. osname .. ")")

  if osname == "Darwin" then
    vim.health.ok("macOS Preview available via `open -a Preview`")
  elseif osname == "Linux" then
    local has_swayimg = vim.fn.executable("swayimg") == 1
    local has_chafa = vim.fn.executable("chafa") == 1
    local has_chafa_cmd = vim.fn.exists(":Chafa") == 2

    if has_swayimg then
      vim.health.ok("swayimg found (preferred external viewer)")
    else
      vim.health.info("swayimg not found")
    end

    if has_chafa then
      if has_chafa_cmd then
        vim.health.ok("chafa found and :Chafa command is defined")
      else
        vim.health.warn(
          "chafa found but :Chafa command is not defined",
          { "Define a user command `:Chafa` that calls chafa, or prefer installing swayimg" }
        )
      end
    else
      vim.health.info("chafa not found")
    end

    if not has_swayimg and not (has_chafa and has_chafa_cmd) then
      vim.health.warn(
        "No recommended external preview tool available",
        {
          "Install swayimg (preferred), or",
          "Install chafa and define a `:Chafa` user command",
        }
      )
    end
  else
    vim.health.info("No built-in external fallback for " .. osname .. " (KGP or custom tooling required)")
  end

  -- Optional integrations
  vim.health.start("Optional integrations")

  if config.options.oil_support then
    local ok = pcall(require, "oil")
    if ok then
      vim.health.ok("oil.nvim support enabled and oil is available")
    else
      vim.health.error(
        "oil_support = true but oil.nvim could not be loaded",
        { "Install and load oil.nvim, or set oil_support = false in setup()" }
      )
    end
  else
    vim.health.info("oil.nvim support is disabled (oil_support = false)")
  end

  -- Mermaid (mmdr)
  local mermaid_opts = config.options.mermaid
  if mermaid_opts and mermaid_opts.enabled then
    if vim.fn.executable("mmdr") == 1 then
      vim.health.ok("mmdr found (Mermaid diagram rendering enabled)")
      if mermaid_opts.cache then
        vim.health.info("Mermaid cache is enabled (stdpath('cache')/image-preview/mermaid/)")
      else
        local max = mermaid_opts.memory_cache_max or 32
        local count = require("image-preview.mermaid").memory_cache_count()
        local limit = max > 0 and tostring(max) or "unlimited"
        vim.health.info(string.format(
          "Mermaid cache is disabled (in-memory, %d/%s diagrams)",
          count, limit
        ))
        if vim.fn.executable("rsvg-convert") ~= 1 then
          vim.health.warn(
            "rsvg-convert not found (required for no-cache Mermaid preview)",
            { "Install librsvg, or set mermaid.cache = true in setup()" }
          )
        end
      end
    else
      vim.health.warn(
        "mmdr not found",
        {
          "Mermaid previews will be skipped.",
          "Install with: cargo install mermaid-rs-renderer",
          "Or: brew tap 1jehuang/mmdr && brew install mmdr",
        }
      )
    end
  else
    vim.health.info("Mermaid support is disabled (mermaid.enabled = false)")
  end

  -- SVG code blocks
  local svg_opts = config.options.svg
  if svg_opts and svg_opts.enabled ~= false then
    if vim.fn.executable("rsvg-convert") == 1 then
      local max = svg_opts.memory_cache_max or 32
      local count = require("image-preview.svg").memory_cache_count()
      local limit = max > 0 and tostring(max) or "unlimited"
      vim.health.ok(string.format(
        "SVG code block preview enabled (in-memory, %d/%s diagrams)",
        count, limit
      ))
    else
      vim.health.info(
        "SVG code block preview requires rsvg-convert",
        { "Install librsvg, or set svg.enabled = false in setup()" }
      )
    end
  else
    vim.health.info("SVG code block preview is disabled (svg.enabled = false)")
  end

  -- Remote images
  local remote_opts = config.options.remote
  if remote_opts and remote_opts.enabled ~= false then
    if vim.fn.executable("curl") == 1 then
      local max = remote_opts.memory_cache_max or 32
      local count = require("image-preview.remote").memory_cache_count()
      local limit = max > 0 and tostring(max) or "unlimited"
      vim.health.ok(string.format(
        "Remote image preview enabled (curl, in-memory %d/%s, max %d bytes, timeout %dms)",
        count, limit, remote_opts.max_size or 0, remote_opts.timeout or 0
      ))
    else
      vim.health.warn(
        "Remote image preview requires curl",
        { "Install curl, or set remote.enabled = false in setup()" }
      )
    end
  else
    vim.health.info("Remote image preview is disabled (remote.enabled = false)")
  end
end

return M
