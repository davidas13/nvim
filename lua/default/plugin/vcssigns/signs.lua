-- Gutter signs for tracked changes in git, hg, and jj buffers.

local M = {}

local ns = vim.api.nvim_create_namespace "vcssigns"

local kinds = {
    add = { text = "┃", hl = "VcsSignsAdd", link = "DiffAdd" },
    change = { text = "┃", hl = "VcsSignsChange", link = "DiffChange" },
    delete = { text = "▁", hl = "VcsSignsDelete", link = "DiffDelete" },
    topdelete = { text = "▔", hl = "VcsSignsTopdelete", link = "DiffDelete" },
    changedelete = {
        text = "~",
        hl = "VcsSignsChangedelete",
        link = "DiffChange",
    },
}

for _, kind in pairs(kinds) do
    vim.api.nvim_set_hl(0, kind.hl, { default = true, link = kind.link })
end

local pending = {}

local function mark(bufnr, row, kind)
    local spec = kinds[kind]
    local last = math.max(0, vim.api.nvim_buf_line_count(bufnr) - 1)
    vim.api.nvim_buf_set_extmark(bufnr, ns, math.min(row, last), 0, {
        sign_text = spec.text,
        sign_hl_group = spec.hl,
        priority = 6,
        right_gravity = false,
    })
end

local function place(bufnr, h)
    if h.type == "add" then
        for row = h.added.start, h.vend do
            mark(bufnr, row - 1, "add")
        end
    elseif h.type == "delete" then
        local kind = h.added.start == 1 and "topdelete" or "delete"
        mark(bufnr, h.added.start - 1, kind)
    elseif h.removed.count == h.added.count then
        for row = h.added.start, h.vend do
            mark(bufnr, row - 1, "change")
        end
    elseif h.removed.count > h.added.count then
        for row = h.added.start, h.vend do
            mark(bufnr, row - 1, "changedelete")
        end
    else
        local split = h.added.start + h.removed.count - 1
        for row = h.added.start, split do
            mark(bufnr, row - 1, "change")
        end
        for row = split + 1, h.vend do
            mark(bufnr, row - 1, "add")
        end
    end
end

--- @param bufnr integer
function M.clear(bufnr)
    if vim.api.nvim_buf_is_valid(bufnr) then
        vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
    end
end

--- @param bufnr integer
--- @param backend table? Backend with get_hunks(bufnr)
function M.refresh(bufnr, backend)
    if not vim.api.nvim_buf_is_valid(bufnr) then
        return
    end
    M.clear(bufnr)
    if not backend or not backend.get_hunks then
        return
    end
    local found = backend.get_hunks(bufnr)
    if not found then
        return
    end
    for _, h in ipairs(found) do
        place(bufnr, h)
    end
end

--- @param bufnr integer
--- @param backend table?
function M.schedule(bufnr, backend)
    if pending[bufnr] then
        vim.fn.timer_stop(pending[bufnr])
    end
    -- timer_start returns a Number that timer_stop accepts; defer_fn returns
    -- a userdata handle on this Neovim version.
    pending[bufnr] = vim.fn.timer_start(100, function()
        pending[bufnr] = nil
        M.refresh(bufnr, backend)
    end)
end

return M
