-- Mercurial backend for vcssigns. hg has no index, so staging means making a
-- commit that holds only the selected lines and leaving the rest in the
-- working copy.

local crlf = require "default.plugin.vcssigns.crlf"
local hunks = require "default.plugin.vcssigns.hunks"
local process = require "default.plugin.vcssigns.process"

local M = {}

local run = process.run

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
--- @param dos boolean
--- @return string[]?
local function parent_lines(root, path, dos)
    local ok, lines = run { "hg", "-R", root, "cat", "-r", ".", path }
    if not ok then
        return
    end
    return crlf.strip(lines, dos)
end

--- @param bufnr integer
--- @return Vcssigns.Hunk[]?
local hunk_cache = {}

local function cached_hunks(bufnr, compute)
    local tick = vim.b[bufnr].changedtick
    local hit = hunk_cache[bufnr]
    if hit and hit.tick == tick then
        return hit.hunks
    end
    local hunks = compute()
    if hunks then
        hunk_cache[bufnr] = { tick = tick, hunks = hunks }
    end
    return hunks
end

--- @param bufnr integer
--- @return Vcssigns.Hunk[]?
function M.get_hunks(bufnr)
    return cached_hunks(bufnr, function()
        local root, path = locate(bufnr)
        if not root then
            return
        end
        local dos = vim.bo[bufnr].fileformat == "dos"
        local base = parent_lines(root, path, dos)
        if not base then
            return
        end
        local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
        return hunks.diff(base, lines)
    end)
end

--- Drop the cached hunks after staging or reset changes the diff base.
--- @param bufnr integer
function M.invalidate(bufnr)
    hunk_cache[bufnr] = nil
end

--- Blame text for every line, from one annotate call and one log per
--- revision that appears.
--- @param bufnr integer
--- @return string[]?
function M.blame_all(bufnr)
    local root, path = locate(bufnr)
    if not root then
        return
    end
    local ok, out =
        run { "hg", "-R", root, "annotate", "-u", "-d", "-n", "-r", ".", path }
    if not ok then
        return
    end
    local revs, rev_by_line = {}, {}
    for i, l in ipairs(out) do
        -- The revision is the number right before the weekday of the date,
        -- so user names with spaces survive.
        local rev = l:match "(%d+)%s+%u%l%l"
        rev_by_line[i] = rev
        if rev then
            revs[rev] = true
        end
    end
    local meta = {}
    for rev in pairs(revs) do
        local mok, m = run {
            "hg",
            "-R",
            root,
            "log",
            "-r",
            rev,
            "-T",
            "{author|user} {date|isodate} {desc|firstline}",
        }
        meta[rev] = mok and table.concat(m, " ") or ""
    end
    local map = {}
    for i, rev in pairs(rev_by_line) do
        map[i] = rev and meta[rev] or ""
    end
    return map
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

    local dos = vim.bo[bufnr].fileformat == "dos"
    local base = parent_lines(root, path, dos)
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
        vim.fn.writefile(crlf.add(staged, dos), path)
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
    local restored, restore_err =
        pcall(vim.fn.writefile, crlf.add(lines, dos), path)
    if not restored then
        problems[#problems + 1] = "restore failed: " .. tostring(restore_err)
    end

    if #problems > 0 then
        return table.concat(problems, "; ")
    end
end

--- @param bufnr integer
--- @param line integer
--- @return string?
function M.blame_line(bufnr, line)
    local root, path = locate(bufnr)
    if not root then
        return
    end
    local ok, out =
        run { "hg", "-R", root, "annotate", "-u", "-d", "-n", "-r", ".", path }
    if not ok or not out[line] then
        return
    end
    local rev = out[line]:match "(%d+)%s+%u%l%l"
    if not rev then
        return out[line]
    end
    local meta_ok, meta = run {
        "hg",
        "-R",
        root,
        "log",
        "-r",
        rev,
        "-T",
        "{author|user} {date|isodate} {desc|firstline}",
    }
    if not meta_ok then
        return
    end
    return table.concat(meta, " ")
end

--- @param bufnr integer
--- @param message string
--- @return string? err
function M.stage_buffer(bufnr, message)
    local root, path = locate(bufnr)
    if not root then
        return "buffer is not in an hg repo"
    end
    local dos = vim.bo[bufnr].fileformat == "dos"
    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    vim.fn.writefile(crlf.add(lines, dos), path)
    local done, out = run { "hg", "-R", root, "commit", "-m", message, path }
    if not done then
        return table.concat(out, "\n")
    end
end

--- @param bufnr integer
--- @return string? err
function M.reset_buffer(bufnr)
    local root, path = locate(bufnr)
    if not root then
        return "buffer is not in an hg repo"
    end
    local dos = vim.bo[bufnr].fileformat == "dos"
    local base = parent_lines(root, path, dos)
    if not base then
        return "cannot read the parent content"
    end
    vim.fn.writefile(crlf.add(base, dos), path)
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, base)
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

    local dos = vim.bo[bufnr].fileformat == "dos"
    local base = parent_lines(root, path, dos)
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
    vim.fn.writefile(crlf.add(updated, dos), path)
end

return M
