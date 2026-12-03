-- Jujutsu backend for vcssigns. jj has no index, so staging means splitting
-- the working-copy change: the unselected lines stay in the parent commit and
-- the new working-copy change holds only the selection.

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
    local root = vim.fs.root(vim.fs.dirname(path), { ".jj" })
    if not root then
        return
    end
    return root, path
end

--- @param root string
--- @param path string Absolute path, required by jj when -R is used
--- @param dos boolean
--- @return string[]?
local function parent_lines(root, path, dos)
    local ok, lines = run { "jj", "-R", root, "file", "show", "-r", "@-", path }
    if not ok then
        -- jj 0.7.x keeps cat at the top level.
        ok, lines = run { "jj", "-R", root, "cat", "-r", "@-", path }
    end
    if not ok then
        return
    end
    return crlf.strip(lines, dos)
end

--- jj commit takes no pathspec, so a commit finalizes every changed file in
--- the working copy. Staging one buffer must not sweep edits made in other
--- files into the parent change.
--- @param root string
--- @param path string
--- @return string[]? others Paths changed next to {path}
local function other_changed(root, path)
    local result = vim.system(
        { "jj", "-R", root, "diff", "--color=never", "--git", "-r", "@" },
        { text = true }
    ):wait()
    local out = vim.split(result.stdout or "", "\n")
    if out[#out] == "" then
        table.remove(out)
    end
    local relpath = vim.fs.relpath(root, path)
    local others = {}
    for _, line in ipairs(out) do
        local changed = line:match "^diff %-%-git a/(.+) b/"
        if changed and changed ~= relpath then
            others[#others + 1] = changed
        end
    end
    return others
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
--- change that appears.
--- @param bufnr integer
--- @return string[]?
function M.blame_all(bufnr)
    local root, path = locate(bufnr)
    if not root then
        return
    end
    local ok, out =
        run { "jj", "-R", root, "file", "annotate", "-r", "@", path }
    if not ok then
        return
    end
    local ids, meta, map = {}, {}, {}
    for i, l in ipairs(out) do
        local id, author = l:match "^(%S+)%s+(%S+)"
        ids[i] = id
        map[i] = author or "?"
        meta[id] = meta[id] or false
    end
    for id in pairs(meta) do
        local dok, d = run {
            "jj",
            "-R",
            root,
            "log",
            "-r",
            id,
            "--no-graph",
            "-T",
            "description.first_line()",
        }
        meta[id] = dok and (d[1] or "") or ""
    end
    for i, id in pairs(ids) do
        map[i] = map[i] .. " - " .. (meta[id] or "")
    end
    return map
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

    local others = other_changed(root, path)
    if #others > 0 then
        return "jj working copy also changes "
            .. table.concat(others, ", ")
            .. ". Commit those first"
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
    local rest = hunks.apply(lines, selected, true)

    local problems = {}

    local committed, commit_err = pcall(function()
        vim.fn.writefile(crlf.add(rest, dos), path)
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
        run { "jj", "-R", root, "file", "annotate", "-r", "@", path }
    if not ok then
        return "blame is not available in jj"
    end
    if not out[line] then
        return
    end
    local id, author = out[line]:match "^(%S+)%s+(%S+)"
    if not id then
        return
    end
    local desc_ok, desc = run {
        "jj",
        "-R",
        root,
        "log",
        "-r",
        id,
        "--no-graph",
        "-T",
        "description.first_line()",
    }
    local summary = desc_ok and (desc[1] or "") or ""
    return (author or "?") .. " - " .. summary
end

--- @param bufnr integer
--- @param message? string
--- @return string? err
function M.stage_buffer(bufnr, message)
    local root, path = locate(bufnr)
    if not root then
        return "buffer is not in a jj repo"
    end
    local others = other_changed(root, path)
    if #others > 0 then
        return "jj working copy also changes "
            .. table.concat(others, ", ")
            .. ". Commit those first"
    end
    local dos = vim.bo[bufnr].fileformat == "dos"
    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    vim.fn.writefile(crlf.add(lines, dos), path)
    local done, out = run { "jj", "-R", root, "commit", "-m", message or "" }
    if not done then
        return table.concat(out, "\n")
    end
end

--- @param bufnr integer
--- @return string? err
function M.reset_buffer(bufnr)
    local root, path = locate(bufnr)
    if not root then
        return "buffer is not in a jj repo"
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
        return "buffer is not in a jj repo"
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
