-- Hunk navigation and the gih text object, shared by the three backends.

local M = {}

--- @param bufnr integer
--- @param backend table
--- @return Vcssigns.Hunk[]?
local function hunks(bufnr, backend)
    if not backend.get_hunks then
        return
    end
    return backend.get_hunks(bufnr)
end

--- @param bufnr integer
--- @param backend table
--- @param direction 'next'|'prev'
function M.nav_hunk(bufnr, backend, direction)
    local found = hunks(bufnr, backend)
    if not found or #found == 0 then
        vim.notify("vcssigns: no hunks in this buffer", vim.log.levels.INFO)
        return
    end
    table.sort(found, function(a, b)
        return a.added.start < b.added.start
    end)

    local cursor = vim.api.nvim_win_get_cursor(0)[1]
    local target
    if direction == "next" then
        for _, h in ipairs(found) do
            if h.added.start > cursor then
                target = h
                break
            end
        end
        target = target or found[1]
    else
        for i = #found, 1, -1 do
            if found[i].added.start < cursor then
                target = found[i]
                break
            end
        end
        target = target or found[#found]
    end

    vim.api.nvim_win_set_cursor(0, { math.max(1, target.added.start), 0 })
    vim.cmd "normal! zv"
end

--- @param bufnr integer
--- @param backend table
--- @return Vcssigns.Hunk?
function M.hunk_at_cursor(bufnr, backend)
    local found = hunks(bufnr, backend)
    if not found or #found == 0 then
        return
    end
    local cursor = vim.api.nvim_win_get_cursor(0)[1]
    local target
    for _, h in ipairs(found) do
        if cursor >= h.added.start and cursor <= h.vend then
            target = h
            break
        end
        if h.added.start > cursor then
            break
        end
    end
    return target or found[1]
end

--- @param bufnr integer
--- @param backend table
function M.select_hunk(bufnr, backend)
    local target = M.hunk_at_cursor(bufnr, backend)
    if not target then
        return
    end

    vim.api.nvim_buf_set_mark(bufnr, "<", target.added.start - 1, 0, {})
    vim.api.nvim_buf_set_mark(bufnr, ">", target.vend - 1, 0, {})
    vim.cmd "normal! gv"
end

return M
