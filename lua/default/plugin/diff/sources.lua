local glyphs = require "default.plugin.diff.glyphs"

local M = {}

local MARKS = { ".jj", ".git", ".hg" }

local function normalize(path)
    return vim.fs.normalize(path)
end

local function output(cmd, cwd)
    local result = vim.system(cmd, { cwd = cwd, text = true }):wait()
    return result.stdout or "", result.code
end

local function read_file(path)
    local handle = io.open(path, "rb")
    if not handle then
        return ""
    end
    local content = handle:read "*a"
    handle:close()
    return content or ""
end

local function nearest_ancestor(file, match)
    local dir = vim.fs.dirname(normalize(file))
    while dir do
        local found = match(dir)
        if found then
            return found
        end
        local parent = vim.fs.dirname(dir)
        if parent == dir then
            return nil
        end
        dir = parent
    end
end

function M.root(file, vcs)
    local marker = "." .. vcs
    return nearest_ancestor(file, function(dir)
        if vim.fn.isdirectory(dir .. "/" .. marker) == 1 then
            return dir
        end
    end)
end

function M.detect_vcs(file)
    return nearest_ancestor(file, function(dir)
        for _, mark in ipairs(MARKS) do
            if vim.fn.isdirectory(dir .. "/" .. mark) == 1 then
                return mark:sub(2)
            end
        end
    end)
end

function M.relative(file, vcs)
    local root = M.root(file, vcs)
    if not root then
        return nil
    end
    return vim.fs.relpath(root, normalize(file))
end

local function vcs_text(revision, file, vcs, rel, root)
    if vcs == "git" then
        local ref = revision == "index" and ":" .. rel or "HEAD:" .. rel
        local text = output({ "git", "show", ref }, root)
        return text
    end
    if vcs == "hg" then
        local text = output({ "hg", "cat", "-r", ".", rel }, root)
        return text
    end
    local text, code = output({ "jj", "cat", "-r", "@-", rel }, root)
    if code ~= 0 then
        text = output({ "jj", "file", "show", "-r", "@-", rel }, root)
    end
    return text
end

function M.read_side(spec, file, vcs)
    if type(spec) == "function" then
        return spec(file, vcs)
    end
    if type(spec) == "table" and spec.rev then
        return M.at_rev(file, vcs, spec.rev)
    end
    if spec == "worktree" then
        return read_file(file)
    end
    local rel = M.relative(file, vcs)
    if not rel then
        return ""
    end
    if type(spec) == "table" and spec.path then
        return read_file(normalize(spec.path .. "/" .. rel))
    end
    local root = M.root(file, vcs)
    if not root then
        return ""
    end
    local revision = type(spec) == "table" and spec.vcs or spec
    if vcs ~= "git" and revision == "index" then
        revision = "head"
    end
    return vcs_text(revision, file, vcs, rel, root)
end

local function parse_status(vcs, text, root)
    local entries = {}
    for line in vim.gsplit(text, "\n", { plain = true }) do
        if line ~= "" then
            local code, path
            if vcs == "git" then
                code = line:sub(1, 2)
                path = line:sub(4)
                if path:find(" -> ", 1, true) then
                    path = vim.split(path, " -> ", { plain = true })[2]
                end
            elseif vcs == "hg" then
                code = line:sub(1, 1)
                path = line:sub(3)
            else
                code, path = line:match "^([MARD?C]) (.+)$"
            end
            if code and path then
                code = vim.trim(code):sub(1, 1)
                path = vim.trim(path)
                if path ~= "" then
                    table.insert(entries, {
                        file = normalize(root .. "/" .. path),
                        status = code,
                    })
                end
            end
        end
    end
    return entries
end

function M.status(file, vcs)
    local root = M.root(file, vcs)
    if not root then
        return {}
    end
    local text
    if vcs == "git" then
        text = output(
            { "git", "status", "--porcelain", "--untracked-files=all" },
            root
        )
    elseif vcs == "hg" then
        text = output({ "hg", "status" }, root)
    else
        text = output({ "jj", "status" }, root)
    end
    return parse_status(vcs, text, root)
end

function M.at_rev(file, vcs, rev)
    local rel = M.relative(file, vcs)
    local root = M.root(file, vcs)
    if not rel or not root then
        return ""
    end
    if vcs == "git" then
        return output({ "git", "show", rev .. ":" .. rel }, root)
    end
    if vcs == "hg" then
        return output({ "hg", "cat", "-r", rev, rel }, root)
    end
    local text, code = output({ "jj", "cat", "-r", rev, rel }, root)
    if code ~= 0 then
        text = output({ "jj", "file", "show", "-r", rev, rel }, root)
    end
    return text
end

function M.history(file, vcs)
    local rel = M.relative(file, vcs)
    local root = M.root(file, vcs)
    if not rel or not root then
        return {}
    end
    local entries = {}
    if vcs == "git" then
        local text =
            output({ "git", "log", "--oneline", "--follow", "--", rel }, root)
        for line in vim.gsplit(text, "\n", { plain = true }) do
            local rev, desc = line:match "^(%S+)%s+(.+)$"
            if rev then
                table.insert(entries, {
                    file = file,
                    rev = rev,
                    status = rev:sub(1, 7),
                    label = rev:sub(1, 7) .. "  " .. desc,
                })
            end
        end
    elseif vcs == "hg" then
        local text = output(
            { "hg", "log", "-f", rel, "--template", "{rev}:{desc}\\n" },
            root
        )
        for line in vim.gsplit(text, "\n", { plain = true }) do
            local rev, desc = line:match "^([^:]+):(.+)$"
            if rev then
                table.insert(entries, {
                    file = file,
                    rev = rev,
                    status = rev,
                    label = rev .. "  " .. desc,
                })
            end
        end
    else
        local text = output({ "jj", "log", "--no-graph", "--", rel }, root)
        local lines = vim.split(text, "\n", { plain = true })
        local index = 1
        while index < #lines do
            local rev = lines[index]:match "^(%S+)"
            local desc = lines[index + 1]
            if rev and desc and desc ~= "" then
                table.insert(entries, {
                    file = file,
                    rev = rev,
                    status = rev:sub(1, 8),
                    label = rev:sub(1, 8) .. "  " .. desc,
                })
            end
            index = index + 2
        end
    end
    return entries
end

local function graph_map(style)
    local glyph = glyphs.get(style)
    return {
        ["*"] = glyph.node,
        ["@"] = glyph.node,
        ["o"] = glyph.node,
        ["|"] = glyph.vertical,
        ["/"] = glyph.last,
        ["\\"] = glyph.branch,
        ["_"] = glyph.dash,
        [":"] = glyph.vertical,
    }
end

local function join_graph(out, pair, replacement)
    local pattern = vim.pesc(pair) .. "(%s+)"
    out = out:gsub(pattern, function(spaces)
        return replacement .. spaces:sub(2)
    end)
    return out:gsub(vim.pesc(pair), replacement)
end

local function render_graph(raw, style)
    local glyph = glyphs.get(style)
    local map = graph_map(style)
    local out = raw:gsub(".", function(char)
        return map[char] or char
    end)
    out = join_graph(
        out,
        glyph.vertical .. glyph.branch,
        glyph.branch .. glyph.dash
    )
    out =
        join_graph(out, glyph.vertical .. glyph.last, glyph.last .. glyph.dash)
    out = join_graph(
        out,
        glyph.node .. " " .. glyph.branch,
        glyph.branch .. glyph.dash
    )
    return out
end

local function log_entry(file, rel, prefix, rev, full, date, author, desc)
    local lines = {
        "commit  " .. full,
        "rev     " .. rev,
        "author  " .. author,
    }
    if date ~= "" then
        table.insert(lines, "date    " .. date)
    end
    if desc ~= "" then
        table.insert(lines, "")
        table.insert(lines, desc)
    end
    return {
        file = file,
        rel = rel,
        rev = rev,
        full = full,
        status = rev,
        label = prefix .. rev .. "  " .. desc,
        graph = prefix,
        graph_hl = "DiffLogGraph",
        tooltip = lines,
    }
end

local function append_path(args, rel)
    if rel and rel ~= "" then
        table.insert(args, "--")
        table.insert(args, rel)
    end
end

local function graph_entries(root, vcs, rel, file, style)
    local entries = {}
    local args
    if vcs == "git" then
        args = {
            "git",
            "log",
            "--graph",
            "--format=%h|%H|%ad|%an|%s",
            "--date=short",
            "--color=never",
        }
        if rel and rel ~= "" then
            table.insert(args, "--follow")
        end
        append_path(args, rel)
    elseif vcs == "hg" then
        args = {
            "hg",
            "log",
            "-G",
            "--color",
            "never",
            "-T",
            "{rev}:{node|short}|{node}|{date|shortdate}|{author}|{desc|firstline}\n",
        }
        if rel and rel ~= "" then
            table.insert(args, "-f")
        end
        append_path(args, rel)
    else
        local template = "change_id.short() \"|\" commit_id.short() \"|\""
            .. " author.name() \"|\" description.first_line() \"\\n\""
        args = { "jj", "log", "--no-pager", "--color=never", "-T", template }
        append_path(args, rel)
    end
    local text = output(args, root)
    for line in vim.gsplit(text, "\n", { plain = true }) do
        local start, rev, full, date, author, desc
        if vcs == "git" then
            start, rev, full, date, author, desc =
                line:match "()(%x+)|(%x+)|([^|]*)|([^|]*)|(.+)$"
        elseif vcs == "hg" then
            start, rev, full, date, author, desc =
                line:match "()(%d+:%x+)|(%x+)|([^|]*)|([^|]*)|(.+)$"
        else
            start, rev, full, author, desc =
                line:match "()(%a+)|(%x+)|([^|]*)|(.*)$"
        end
        if start then
            table.insert(
                entries,
                log_entry(
                    file or "",
                    rel or "",
                    render_graph(line:sub(1, start - 1), style),
                    rev,
                    full,
                    date or "",
                    author,
                    desc
                )
            )
        elseif line:match "[*|\\/:@_]" then
            local graph = render_graph(line, style)
            table.insert(entries, {
                file = "",
                rel = "",
                label = graph,
                graph = graph,
                graph_hl = "DiffLogGraph",
                kind = "graph",
            })
        end
    end
    return entries
end

function M.log_graph(file, vcs, style)
    local rel = M.relative(file, vcs)
    local root = M.root(file, vcs)
    if not rel or not root then
        return {}
    end
    return graph_entries(root, vcs, rel, file, style)
end

function M.repo_log_graph(vcs, style)
    local probe = vim.fn.getcwd() .. "/__diff_explorer_probe__"
    local root = M.root(probe, vcs)
    if not root then
        return {}
    end
    return graph_entries(root, vcs, nil, nil, style)
end

function M.commit_files(rev, vcs)
    local probe = vim.fn.getcwd() .. "/__diff_explorer_probe__"
    local root = M.root(probe, vcs)
    if not root or not rev or rev == "" then
        return {}
    end
    local text
    if vcs == "git" then
        text = output({
            "git",
            "show",
            "--format=",
            "--name-status",
            "--first-parent",
            rev,
        }, root)
    elseif vcs == "hg" then
        text = output({ "hg", "status", "--change", rev }, root)
    else
        text = output({ "jj", "diff", "--no-pager", "-s", "-r", rev }, root)
    end
    local entries = {}
    for line in vim.gsplit(text, "\n", { plain = true }) do
        local code, path
        if vcs == "git" then
            local fields = vim.split(line, "\t", { plain = true })
            if #fields >= 2 then
                code, path = fields[1], fields[#fields]
            end
        else
            code, path = line:match "^(%a+)%s+(.+)$"
        end
        if code and path and path ~= "" then
            if path:find(" => ", 1, true) then
                path = vim.split(path, " => ", { plain = true })[2]
            end
            path = vim.trim(path)
            table.insert(entries, {
                file = normalize(root .. "/" .. path),
                rel = path,
                rev = rev,
                status = code:sub(1, 1),
                label = code:sub(1, 1) .. "  " .. path,
            })
        end
    end
    return entries
end

local function split_conflict(text)
    local ours, base, theirs = {}, {}, {}
    local mode
    for line in vim.gsplit(text, "\n", { plain = true }) do
        if line:match "^<<<<<<<" then
            mode = "ours"
        elseif line:match "^|||||||" or line:match "^%%%%%%%" then
            mode = "base"
        elseif
            line:match "^=======$" or (line:match "^+++++++" and mode == "base")
        then
            mode = "theirs"
        elseif line:match "^>>>>>>>" then
            mode = nil
        elseif line:match "^+++++++ Contents of side #1" then
            mode = "ours"
        elseif mode then
            local target = mode == "ours" and ours
                or mode == "base" and base
                or theirs
            table.insert(target, line)
        end
    end
    return table.concat(ours, "\n"),
        table.concat(base, "\n"),
        table.concat(theirs, "\n")
end

function M.conflicts(file, vcs)
    local root = M.root(file, vcs)
    if not root then
        return {}
    end
    local text
    if vcs == "git" then
        text = output({ "git", "diff", "--name-only", "--diff-filter=U" }, root)
    elseif vcs == "hg" then
        text = output({ "hg", "resolve", "-l" }, root)
    else
        text = output({ "jj", "resolve", "--list" }, root)
    end
    local entries = {}
    for line in vim.gsplit(text, "\n", { plain = true }) do
        local rel
        if vcs == "git" then
            rel = line
        else
            local code
            code, rel = line:match "^([UCMRA?])%s+(.+)$"
        end
        if rel and vim.trim(rel) ~= "" then
            rel = vim.trim(rel)
            table.insert(entries, {
                file = vim.fs.normalize(root .. "/" .. rel),
                status = "C",
                label = "C  " .. rel,
            })
        end
    end
    return entries
end

function M.conflict_sides(file, vcs)
    local rel = M.relative(file, vcs)
    local root = M.root(file, vcs)
    if not rel or not root then
        return "", "", ""
    end
    if vcs == "git" then
        local ours = output({ "git", "show", ":2:" .. rel }, root)
        local base = output({ "git", "show", ":1:" .. rel }, root)
        local theirs = output({ "git", "show", ":3:" .. rel }, root)
        return ours, base, theirs
    end
    return split_conflict(read_file(file))
end

return M
