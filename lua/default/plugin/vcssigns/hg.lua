-- Mercurial backend for vcssigns. hg has no index, so staging means making a
-- commit that holds only the selected lines and leaving the rest in the
-- working copy.

local hunks = require "default.plugin.vcssigns.hunks"

local M = {}

--- @param args string[]
--- @return boolean ok
--- @return string[] output Error lines when the command fails
local function run(args)
    local result = vim.system(args, { text = true }):wait()
    local out = vim.split(result.stdout or "", "\n")
    if out[#out] == "" then
        table.remove(out)
    end
    if result.code == 0 then
        return true, out
    end
    local err = vim.split(result.stderr or "", "\n", { trimempty = true })
    if #err > 0 then
        return false, err
    end
    return false, out
end

--- @param bufnr integer
--- @return string? root
--- @return string? path
local function locate(bufnr)
    local path = vim.api.nvim_buf_get_name(bufnr)
    if path == "" then
        return
    end
    local root = vim.fs.root(vim.fs.dirname(path), { ".hg" })
    if not root then
        return
    end
    return root, path
end

--- @param root string
--- @param path string
--- @return string[]?
local function parent_lines(root, path)
    local ok, lines = run { "hg", "-R", root, "cat", "-r", ".", path }
    if not ok then
        return
    end
    return lines
end

--- Stage the selected lines of {bufnr} into a new hg commit.
--- @param bufnr integer
--- @param top integer
--- @param bot integer
--- @param message string hg rejects an empty description
--- @return string? err
function M.stage_selection(bufnr, top, bot, message)
    local root, path = locate(bufnr)
    if not root then
        return "buffer is not in an hg repo"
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
    local staged = hunks.apply(base, selected)

    local problems = {}

    local committed, commit_err = pcall(function()
        vim.fn.writefile(staged, path)
        local done, out =
            run { "hg", "-R", root, "commit", "-m", message, path }
        if not done then
            error(table.concat(out, "\n"), 0)
        end
    end)
    if not committed then
        problems[#problems + 1] = "commit failed: " .. tostring(commit_err)
    end

    -- The working copy keeps the full buffer content, so the write back runs
    -- even when the commit was rejected.
    local restored, restore_err = pcall(vim.fn.writefile, lines, path)
    if not restored then
        problems[#problems + 1] = "restore failed: " .. tostring(restore_err)
    end

    if #problems > 0 then
        return table.concat(problems, "; ")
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
        return "buffer is not in an hg repo"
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
