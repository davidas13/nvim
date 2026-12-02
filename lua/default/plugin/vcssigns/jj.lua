-- Jujutsu backend for vcssigns. jj has no index, so staging means splitting
-- the working-copy change: the unselected lines stay in the parent commit and
-- the new working-copy change holds only the selection.

local hunks = require "default.plugin.vcssigns.hunks"

local M = {}

--- @param args string[]
--- @return boolean ok
--- @return string[] output
local function run(args)
    local out = vim.fn.systemlist(args)
    return vim.v.shell_error == 0, out
end

--- @param bufnr integer
--- @return string? root
--- @return string? path
local function locate(bufnr)
    local path = vim.api.nvim_buf_get_name(bufnr)
    if path == "" then
        return
    end
    local root = vim.fs.root(vim.fs.dirname(path), { ".jj" })
    if not root then
        return
    end
    return root, path
end

--- @param root string
--- @param path string Absolute path, required by jj when -R is used
--- @return string[]?
local function parent_lines(root, path)
    local ok, lines = run { "jj", "-R", root, "cat", "-r", "@-", path }
    if not ok then
        return
    end
    return lines
end

--- Stage the selected lines of {bufnr} into a new jj change.
--- @param bufnr integer
--- @param top integer
--- @param bot integer
--- @param message? string Defaults to an empty description
--- @return string? err
function M.stage_selection(bufnr, top, bot, message)
    local root, path = locate(bufnr)
    if not root then
        return "buffer is not in a jj repo"
    end

    local base = parent_lines(root, path)
    if not base then
        return "cannot read the parent content"
    end

    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    local selected = hunks.partial(hunks.diff(base, lines), top, bot)
    if not selected then
        return "no change in the selected range"
    end
    hunks.fill(selected, base, lines, top, bot)
    local rest = hunks.apply(lines, selected, true)

    local ok, err = pcall(function()
        vim.fn.writefile(rest, path)
        local done, out = run {
            "jj",
            "-R",
            root,
            "commit",
            "-m",
            message or "",
        }
        if not done then
            error(table.concat(out, "\n"), 0)
        end
    end)
    vim.fn.writefile(lines, path)
    if not ok then
        return tostring(err)
    end
end

--- Put the parent version of the selected lines back into the buffer and
--- working copy.
--- @param bufnr integer
--- @param top integer
--- @param bot integer
--- @return string? err
function M.reset_selection(bufnr, top, bot)
    local root, path = locate(bufnr)
    if not root then
        return "buffer is not in a jj repo"
    end

    local base = parent_lines(root, path)
    if not base then
        return "cannot read the parent content"
    end

    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    local selected = hunks.partial(hunks.diff(base, lines), top, bot)
    if not selected then
        return "no change in the selected range"
    end
    hunks.fill(selected, base, lines, top, bot)

    local updated = hunks.apply(lines, selected, true)
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, updated)
    vim.fn.writefile(updated, path)
end

return M
