-- On Linux, use the base16 palette that wallust generates from the wallpaper
-- (~/.config/nvim/lua/wallust_palette.lua). Everywhere else, or before wallust
-- has run, fall back to dracula.
local has_wallust = vim.uv.os_uname().sysname == "Linux"
  and pcall(require, "wallust_palette")

return {
  -- add dracula
  -- { "Mofiqul/dracula.nvim" },
  { "maxmx03/dracula.nvim", name = "dracula" },

  -- installs NORD
  { "arcticicestudio/nord-vim", name = "nord" }, -- offical one but it
  -- looks weird

  -- Installs catppuccin
  {
    "catppuccin/nvim",
    name = "catppuccin",
    priority = 1000,
    opts = { flavour = "frappe" },
  },

  -- base16 engine for the wallust palette
  { "nvim-mini/mini.base16", version = false, lazy = true },

  -- Configure LazyVim's colorscheme
  {
    "LazyVim/LazyVim",
    opts = {
      colorscheme = has_wallust
          and function()
            package.loaded["wallust_palette"] = nil -- pick up a fresh palette
            require("mini.base16").setup({ palette = require("wallust_palette") })
            vim.g.colors_name = "wallust"
          end
        or "dracula",
      -- colorscheme = "nord",
      -- colorscheme = "catppucin"
    },
  },
}
