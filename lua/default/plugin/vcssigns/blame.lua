-- Blame of the current line. jj 0.7.1 has no blame or annotate command.

local float = require "default.plugin.vcssigns.float"

local M = {}

--- @param bufnr integer
--- @param backend table
--- @param name string
--- @return integer? window
function M.blame_line(bufnr, backend, name)
    local line = vim.api.nvim_win_get_cursor(0)[1]
    local text
    if backend.blame_line then
        text = backend.blame_line(bufnr, line)
    end
    if not text then
        text = "blame is not available in " .. name .. " 0.7.1"
    end
    return float.open({ text }, nil)
end

return M
