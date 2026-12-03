-- Git backend for vcssigns. The base of a staged range is the index, not
-- HEAD: an earlier partial stage already moved some buffer lines into it.

local crlf = require "default.plugin.vcssigns.crlf"
local hunks = require "default.plugin.vcssigns.hunks"
local process = require "default.plugin.vcssigns.process"

local M = {}

local run = process.run

--- @param bufnr integer
--- @return string? root
--- @return string? relpath
local function locate(bufnr)
    local path = vim.api.nvim_buf_get_name(bufnr)
    if path == "" then
        return
    end
    local dir = vim.fs.dirname(path)
    local root = vim.fs.root(dir, { ".git" })
    if not root then
        return
    end
    local ok, found =
        run { "git", "-C", dir, "ls-files", "--full-name", "--", path }
    if not ok or not found[1] then
        return
    end
    return root, found[1]
end

--- @param root string
--- @param relpath string
--- @param dos boolean
--- @return string[]?
local function base_lines(root, relpath, dos)
    local ok, lines = run { "git", "-C", root, "show", ":" .. relpath }
    if not ok then
        return
    end
    if dos then
        for i, line in ipairs(lines) do
            lines[i] = line:gsub("\r$", "")
        end
    end
    return lines
end

--- A CRLF file needs a CR at the end of each patch body line. Lines already
--- carrying one are left alone so the byte is never doubled.
--- @param patch string[]
--- @return string[]
local function crlf_patch(patch)
    local body = false
    local out = {}
    for _, line in ipairs(patch) do
        if line:sub(1, 2) == "@@" then
            body = true
        elseif body and line:sub(-1) ~= "\r" then
            line = line .. "\r"
        end
        out[#out + 1] = line
    end
    return out
end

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
        local root, relpath = locate(bufnr)
        if not root or not relpath then
            return
        end
        local dos = vim.bo[bufnr].fileformat == "dos"
        local base = base_lines(root, relpath, dos)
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

--- Blame text for every line, fetched with one porcelain call.
--- @param bufnr integer
--- @return string[]?
function M.blame_all(bufnr)
    local root, relpath = locate(bufnr)
    if not root or not relpath then
        return
    end
    local count = vim.api.nvim_buf_line_count(bufnr)
    local ok, out = run {
        "git",
        "-C",
        root,
        "blame",
        "-L",
        "1," .. count,
        "--line-porcelain",
        "--",
        relpath,
    }
    if not ok then
        return
    end
    local map, author, date, summary = {}, "?", "", "?"
    for _, l in ipairs(out) do
        if l:sub(1, 7) == "author " then
            author = l:sub(8)
        elseif l:sub(1, 12) == "author-time " then
            local time = tonumber(l:sub(13))
            date = time and os.date("%Y-%m-%d", time) or ""
        elseif l:sub(1, 8) == "summary " then
            summary = l:sub(9)
        elseif l:sub(1, 1) == "\t" then
            map[#map + 1] = (author or "?")
                .. ", "
                .. date
                .. " - "
                .. (summary or "?")
        end
    end
    return map
end

--- Stage the selected lines of {bufnr} into the git index.
--- @param bufnr integer
--- @param top integer
--- @param bot integer
--- @return string? err
function M.stage_selection(bufnr, top, bot)
    local root, relpath = locate(bufnr)
    if not root or not relpath then
        return "buffer is not a tracked git file"
    end

    local dos = vim.bo[bufnr].fileformat == "dos"
    local base = base_lines(root, relpath, dos)
    if not base then
        return "cannot read the index entry"
    end

    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    local all = hunks.diff(base, lines)
    local selected = hunks.partial(all, top, bot)
    if not selected then
        return "no change in the selected range"
    end
    hunks.fill(selected, base, lines, top, bot)

    local patch = hunks.patch(relpath, { selected })
    if dos then
        patch = crlf_patch(patch)
    end

    local ok, out = run({
        "git",
        "-C",
        root,
        "apply",
        "--whitespace=nowarn",
        "--cached",
        "--unidiff-zero",
        "-",
    }, table.concat(patch, "\n") .. "\n")
    if not ok then
        return table.concat(out, "\n")
    end
end

--- @param bufnr integer
--- @param line integer
--- @return string?
function M.blame_line(bufnr, line)
    local root, relpath = locate(bufnr)
    if not root or not relpath then
        return
    end
    local ok, out = run {
        "git",
        "-C",
        root,
        "blame",
        "-L",
        line .. "," .. line,
        "--line-porcelain",
        "--",
        relpath,
    }
    if not ok then
        return
    end
    local author, time, summary
    for _, l in ipairs(out) do
        if l:sub(1, 7) == "author " then
            author = l:sub(8)
        elseif l:sub(1, 12) == "author-time " then
            time = tonumber(l:sub(13))
        elseif l:sub(1, 8) == "summary " then
            summary = l:sub(9)
        end
    end
    local date = time and os.date("%Y-%m-%d", time) or ""
    return (author or "?") .. ", " .. date .. " - " .. (summary or "")
end

--- @param bufnr integer
--- @return string? err
function M.stage_buffer(bufnr)
    local root, relpath = locate(bufnr)
    if not root or not relpath then
        return "buffer is not a tracked git file"
    end
    local dos = vim.bo[bufnr].fileformat == "dos"
    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    vim.fn.writefile(crlf.add(lines, dos), vim.api.nvim_buf_get_name(bufnr))
    local ok, out = run { "git", "-C", root, "add", "--", relpath }
    if not ok then
        return table.concat(out, "\n")
    end
end

--- @param bufnr integer
--- @return string? err
function M.reset_buffer(bufnr)
    local root, relpath = locate(bufnr)
    if not root or not relpath then
        return "buffer is not a tracked git file"
    end
    local ok, out = run { "git", "-C", root, "restore", "--", relpath }
    if not ok then
        return table.concat(out, "\n")
    end
    local path = vim.api.nvim_buf_get_name(bufnr)
    local dos = vim.bo[bufnr].fileformat == "dos"
    local restored = crlf.strip(vim.fn.readfile(path), dos)
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, restored)
end

--- Put the base version of the selected lines back into the buffer.
--- @param bufnr integer
--- @param top integer
--- @param bot integer
--- @return string? err
function M.reset_selection(bufnr, top, bot)
    local root, relpath = locate(bufnr)
    if not root or not relpath then
        return "buffer is not a tracked git file"
    end

    local dos = vim.bo[bufnr].fileformat == "dos"
    local base = base_lines(root, relpath, dos)
    if not base then
        return "cannot read the index entry"
    end

    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    local selected = hunks.partial(hunks.diff(base, lines), top, bot)
    if not selected then
        return "no change in the selected range"
    end
    hunks.fill(selected, base, lines, top, bot)

    vim.api.nvim_buf_set_lines(
        bufnr,
        top - 1,
        bot,
        false,
        selected.removed.lines
    )
end

return M
