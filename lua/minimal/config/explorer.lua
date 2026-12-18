-- Setup -------------------------------------------------------------------
-- File explorer for the minimal profile. The feature check on the runtime
-- file covers nightly builds that ship nvim.dir before their version string
-- reaches 0.13.0; versions without it fall back to netrw.
local has_dir = vim.fn.filereadable(vim.env.VIMRUNTIME .. "/lua/nvim/dir.lua")
    == 1

if has_dir then
    -- Loaded during init.lua, before runtime plugins, so netrw never loads
    -- and :edit <dir> is handled by the built-in dir plugin.
    vim.g.loaded_netrw = 1
    vim.g.loaded_netrwPlugin = 1
end

local netrw_loaded = false
vim.keymap.set("n", "<leader>e", function()
    local dir = vim.fn.getcwd()
    if has_dir then
        vim.cmd("edit " .. vim.fn.fnameescape(dir))
    else
        if not netrw_loaded then
            pcall(vim.cmd.packadd, "netrw")
            netrw_loaded = true
        end
        vim.cmd("Explore " .. vim.fn.fnameescape(dir))
    end
end, { silent = true, desc = "File Explorer (cwd)", noremap = true })
-- }}}
