-- Blame of the current line. jj 0.7.1 has no blame or annotate command.

local float = require "default.plugin.vcssigns.float"

local M = {}

local current_win = nil

local function close()
    if current_win and vim.api.nvim_win_is_valid(current_win) then
        vim.api.nvim_win_close(current_win, true)
    end
    current_win = nil
end

local inline_ns = vim.api.nvim_create_namespace "vcssigns_blame"
local enabled = {}
local pending = {}
local cache = {}

--- Drop the per-line blame cache, for example after staging changed the
--- history a line belongs to.
--- @param bufnr integer
function M.clear_cache(bufnr)
    cache[bufnr] = nil
end

--- @param bufnr integer
--- @param backend table
--- @param name string
--- @return integer? window
function M.blame_line(bufnr, backend, name)
    close()
    local line = vim.api.nvim_win_get_cursor(0)[1]
    local text
    if backend.blame_line then
        text = backend.blame_line(bufnr, line)
    end
    if not text then
        text = "blame is not available in " .. name
    end
    current_win = float.open({ text }, nil)
    -- The popup describes one line, so any cursor move in the source
    -- buffer closes it.
    vim.api.nvim_create_autocmd("CursorMoved", {
        buffer = bufnr,
        once = true,
        callback = close,
    })
    return current_win
end

--- @param bufnr integer
--- @param backend table
--- @param name string
function M.update(bufnr, backend, name)
    if not enabled[bufnr] then
        return
    end
    vim.api.nvim_buf_clear_namespace(bufnr, inline_ns, 0, -1)
    if not backend.blame_all then
        return
    end
    local tick = vim.b[bufnr].changedtick
    local cached = cache[bufnr]
    if not cached or cached.tick ~= tick then
        cached = { tick = tick, map = backend.blame_all(bufnr) or {} }
        cache[bufnr] = cached
    end
    local line = vim.api.nvim_win_get_cursor(0)[1]
    local text = cached.map[line]
    if not text then
        return
    end
    vim.api.nvim_buf_set_extmark(bufnr, inline_ns, line - 1, 0, {
        virt_text = { { " " .. text, "Comment" } },
        virt_text_pos = "eol",
        hl_mode = "combine",
    })
end

--- @param bufnr integer
--- @param backend table?
--- @param name string?
function M.schedule(bufnr, backend, name)
    if not enabled[bufnr] then
        return
    end
    if pending[bufnr] then
        vim.fn.timer_stop(pending[bufnr])
    end
    -- timer_start returns a Number that timer_stop accepts; defer_fn returns
    -- a userdata handle on this Neovim version.
    pending[bufnr] = vim.fn.timer_start(100, function()
        pending[bufnr] = nil
        if vim.api.nvim_buf_is_valid(bufnr) then
            M.update(bufnr, backend, name)
        end
    end)
end

--- @param bufnr integer
--- @param backend table
--- @param name string
function M.toggle(bufnr, backend, name)
    enabled[bufnr] = not enabled[bufnr]
    if enabled[bufnr] then
        M.update(bufnr, backend, name)
    else
        vim.api.nvim_buf_clear_namespace(bufnr, inline_ns, 0, -1)
    end
end

return M
