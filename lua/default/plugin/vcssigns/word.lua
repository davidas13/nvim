-- Word level highlights inside changed lines.

local M = {}

local ns = vim.api.nvim_create_namespace "vcssigns_words"
local enabled = {}
local pending = {}

--- @param bufnr integer
function M.clear(bufnr)
    if vim.api.nvim_buf_is_valid(bufnr) then
        vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
    end
end

local function mark_words(bufnr, row, before, after)
    local changes = vim.diff(before, after, { result_type = "indices" })
    for _, change in ipairs(changes) do
        local _, _, start_b, count_b = unpack(change)
        if count_b > 0 then
            -- vim.diff indices are one based, extmark columns are zero based.
            local col = start_b - 1
            vim.api.nvim_buf_set_extmark(bufnr, ns, row, col, {
                end_col = col + count_b,
                hl_group = "DiffAdd",
                priority = 5,
            })
        end
    end
end

--- @param bufnr integer
--- @param backend table
function M.update(bufnr, backend)
    if not enabled[bufnr] or not backend.get_hunks then
        return
    end
    M.clear(bufnr)
    local found = backend.get_hunks(bufnr)
    if not found then
        return
    end
    for _, h in ipairs(found) do
        local n = math.min(#h.removed.lines, #h.added.lines)
        for i = 1, n do
            mark_words(
                bufnr,
                h.added.start + i - 2,
                h.removed.lines[i],
                h.added.lines[i]
            )
        end
    end
end

--- @param bufnr integer
--- @param backend table?
function M.schedule(bufnr, backend)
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
            M.update(bufnr, backend)
        end
    end)
end

--- @param bufnr integer
--- @param backend table
function M.toggle(bufnr, backend)
    enabled[bufnr] = not enabled[bufnr]
    if enabled[bufnr] then
        M.update(bufnr, backend)
    else
        M.clear(bufnr)
    end
end

return M
