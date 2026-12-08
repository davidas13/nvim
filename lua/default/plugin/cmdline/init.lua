-- Setup ------------------------------------------------------------------- {{{
-- Routes the `:` key through Snacks.input, so the command line is a real
-- buffer with Normal, Visual and Insert mode editing. Every other cmdline
-- entry (`/`, `q:`, `@:`, mappings) keeps the native command line.
local snacks = require "snacks"

local M = {}

local function execute(text)
    vim.fn.histadd(":", text)
    local ok, err = pcall(vim.cmd, text)
    if not ok then
        vim.notify(err, vim.log.levels.ERROR)
    end
end

--- Open the command line input, prefilled with an optional Ex range.
---@param prefix? string
---@return snacks.win?
function M.open(prefix)
    prefix = prefix or ""
    if vim.bo.filetype == "snacks_input" then
        return
    end
    local win = snacks.input(
        { prompt = "", default = prefix, completion = "cmdline" },
        function(text)
            if text and text ~= "" then
                execute(text)
            end
        end
    )
    -- An empty prompt still reserves a status column, which would indent
    -- the command text.
    vim.wo[win.win].statuscolumn = ""
    return win
end

vim.keymap.set("n", ":", function()
    local count = vim.v.count
    M.open(count > 0 and (".,.+" .. (count - 1)) or "")
end, { desc = "Command line", silent = true })

vim.keymap.set("x", ":", function()
    local first, last = vim.fn.line "v", vim.fn.line "."
    if first > last then
        first, last = last, first
    end
    M.open(first .. "," .. last)
end, { desc = "Command line range", silent = true })
-- }}}
return M
