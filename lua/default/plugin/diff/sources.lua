local graph_module = require "default.plugin.diff.graph"

local M = {}

local MARKS = { ".jj", ".git", ".hg" }

-- Mode date keeps the graph output identical to gitgraph.nvim. Mode topo is a
-- separate opt-in because it changes commit order and lanes.
local log_order = "date"

local function order_flag()
    if log_order == "topo" then
        return "--topo-order"
    end
    return "--date-order"
end

function M.set_log_order(order)
    log_order = order == "topo" and "topo" or "date"
end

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

local function append_path(args, rel)
    if rel and rel ~= "" then
        table.insert(args, "--")
        table.insert(args, rel)
    end
end

local function parse_git_line(line)
    return line:match "(%x+)|([^|]*)|(%x+)|([^|]*)|([^|]*)|([^|]*)|(.+)$"
end

local function parse_decor(decor)
    local branches, tags = {}, {}
    decor = (decor or ""):gsub("[()]", "")
    for part in vim.gsplit(decor, ", ", { plain = true }) do
        part = vim.trim(part)
        if part ~= "" then
            if part:match "^tag:" then
                table.insert(tags, part)
            else
                table.insert(branches, part)
            end
        end
    end
    return branches, tags
end

local function tooltip_lines(row)
    local lines = {
        "commit  " .. (row.full or ""),
        "rev     " .. (row.rev or ""),
        "author  " .. (row.author or ""),
    }
    if row.date and row.date ~= "" then
        table.insert(lines, "date    " .. row.date)
    end
    if row.desc and row.desc ~= "" then
        table.insert(lines, "")
        table.insert(lines, row.desc)
    end
    return lines
end

local function entries_from_graph(rows, file, rel, style)
    local entries = {}
    for _, row in ipairs(rows) do
        table.insert(entries, {
            file = file or "",
            rel = rel or "",
            rev = row.rev,
            full = row.full,
            status = row.rev,
            label = row.label,
            graph = row.graph,
            graph_style = style,
            highlights = row.highlights,
            desc = row.desc,
            date = row.date,
            author = row.author,
            branch_names = row.branch_names,
            tags = row.tags,
            parents = row.parents,
            row_role = row.row_role,
            tooltip = tooltip_lines(row),
            kind = "commit",
        })
    end
    return entries
end

local function normalize_parent(parent)
    if not parent or parent == "" or parent:sub(1, 3) == "-1:" then
        return nil
    end
    return parent:match ".-:([%w]+)$" or parent
end

local function git_log_args(rel, offset, limit)
    local args = {
        "git",
        "log",
        "--format=%h|%p|%H|%ad|%an|%d|%s",
        "--date=format:%H:%M:%S %d-%m-%Y",
        "--color=never",
        order_flag(),
    }
    if limit then
        table.insert(args, "--skip=" .. tostring((offset or 1) - 1))
        table.insert(args, "--max-count=" .. tostring(limit))
    end
    append_path(args, rel)
    return args
end

local function parse_git_commits(text)
    local commits = {}
    for line in vim.gsplit(text or "", "\n", { plain = true }) do
        local hash, parents, full, date, author, decor, msg =
            parse_git_line(line)
        if hash then
            local branches, tags = parse_decor(decor)
            table.insert(commits, {
                hash = hash,
                parents = vim.split(parents or "", " ", { plain = true }),
                full = full,
                date = date,
                author = author,
                msg = msg,
                branch_names = branches,
                tags = tags,
            })
        end
    end
    return commits
end

local function raw_git(root, rel, offset, limit)
    return parse_git_commits(output(git_log_args(rel, offset, limit), root))
end

local function normalize_hg_parent(parent)
    parent = normalize_parent(parent)
    if parent and parent:match "^%x+$" then
        return parent:sub(1, 12)
    end
    return parent
end

local function raw_hg(root, rel)
    local args = {
        "hg",
        "log",
        "--color",
        "never",
        "-T",
        "{node|short}|{p1}|{p2}|{node}|{date|shortdate}|{author}|{branch}|{desc|firstline}\n",
    }
    append_path(args, rel)
    local commits = {}
    for line in vim.gsplit(output(args, root), "\n", { plain = true }) do
        local hash, p1, p2, full, date, author, branch, msg =
            line:match "([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|(.+)$"
        if hash and hash ~= "" then
            local parents = {}
            for _, parent in ipairs {
                normalize_hg_parent(p1),
                normalize_hg_parent(p2),
            } do
                if parent then
                    table.insert(parents, parent)
                end
            end
            table.insert(commits, {
                hash = hash,
                parents = parents,
                full = full,
                date = date,
                author = author,
                msg = msg,
                branch_names = branch and branch ~= "" and { branch } or {},
                tags = {},
            })
        end
    end
    return commits
end

local function raw_jj(root, rel)
    local template = "change_id.short() \"|\" commit_id.short() \"|\""
        .. " author.name() \"|\" description.first_line() \"\\n\""
    local args = { "jj", "log", "--no-pager", "--color=never", "-T", template }
    append_path(args, rel)
    local commits = {}
    for line in vim.gsplit(output(args, root), "\n", { plain = true }) do
        local hash, full, author, msg = line:match "([%a]+)|(%x+)|([^|]*)|(.*)$"
        if hash then
            table.insert(commits, {
                hash = hash,
                parents = {},
                full = full,
                date = "",
                author = author,
                msg = msg,
                branch_names = {},
                tags = {},
            })
        end
    end
    for index, commit in ipairs(commits) do
        local parent = commits[index + 1]
        if parent then
            commit.parents = { parent.hash }
        end
    end
    return commits
end

function M.repo_log_child_index(vcs)
    local probe = vim.fn.getcwd() .. "/__diff_explorer_probe__"
    local root = M.root(probe, vcs)
    if not root then
        return {}
    end
    return M.build_child_index(root, vcs)
end

function M.build_child_index(root, vcs, rel)
    local map = {}
    if vcs == "git" then
        local args = { "git", "log", "--format=%h|%p", order_flag() }
        append_path(args, rel)
        for line in vim.gsplit(output(args, root), "\n", { plain = true }) do
            local hash, parents = line:match "^(%x+)|(.*)$"
            if hash then
                for parent in parents:gmatch "%x+" do
                    map[parent] = map[parent] or {}
                    table.insert(map[parent], hash)
                end
            end
        end
        return map
    end
    local reader = ({ hg = raw_hg, jj = raw_jj })[vcs] or raw_git
    for _, commit in ipairs(reader(root, rel)) do
        for _, parent in ipairs(commit.parents or {}) do
            map[parent] = map[parent] or {}
            table.insert(map[parent], commit.hash)
        end
    end
    return map
end

local function entries_from_commits(
    commits,
    root,
    vcs,
    rel,
    file,
    style,
    first,
    limit,
    child_map
)
    local rows = graph_module.render(
        commits,
        style,
        child_map or M.build_child_index(root, vcs, rel)
    )
    local from = first > 1 and 3 or 1
    local to = from + limit * 2 - 1
    local selected = {}
    for index = from, math.min(to, #rows) do
        table.insert(selected, rows[index])
    end
    local entries = entries_from_graph(selected, file, rel, style)
    local commit_counter = 0
    for _, entry in ipairs(entries) do
        if entry.row_role == "metadata" then
            commit_counter = commit_counter + 1
        end
        entry.commit_index = (first or 1) + commit_counter - 1
    end
    return entries
end

local function graph_entries(
    root,
    vcs,
    rel,
    file,
    style,
    indent,
    offset,
    limit,
    child_map
)
    if not limit then
        local reader = ({ git = raw_git, hg = raw_hg, jj = raw_jj })[vcs]
            or raw_git
        local rows = graph_module.render(reader(root, rel), style)
        local entries = entries_from_graph(rows, file, rel, style)
        local commit_counter = 0
        for _, entry in ipairs(entries) do
            if entry.row_role == "metadata" then
                commit_counter = commit_counter + 1
            end
            entry.commit_index = commit_counter
        end
        return entries
    end

    local first = offset or 1
    local start = first > 1 and first - 1 or 1
    local count = limit + (first > 1 and 2 or 1)
    local commits
    if vcs == "git" then
        commits = raw_git(root, rel, start, count)
    else
        local all = ({ hg = raw_hg, jj = raw_jj })[vcs] or raw_git
        local source = all(root, rel)
        commits = {}
        for index = start, math.min(start + count - 1, #source) do
            table.insert(commits, source[index])
        end
    end

    return entries_from_commits(
        commits,
        root,
        vcs,
        rel,
        file,
        style,
        first,
        limit,
        child_map
    )
end

function M.repo_log_graph_chunk(vcs, style, indent, offset, limit, child_map)
    local probe = vim.fn.getcwd() .. "/__diff_explorer_probe__"
    local root = M.root(probe, vcs)
    if not root then
        return {}, false
    end
    local entries = graph_entries(
        root,
        vcs,
        nil,
        nil,
        style,
        nil,
        offset or 1,
        limit or 100,
        child_map
    )
    local has_more = #entries >= (limit or 100) * 2
    return entries, has_more
end

function M.repo_log_total_rows(vcs)
    local probe = vim.fn.getcwd() .. "/__diff_explorer_probe__"
    local root = M.root(probe, vcs)
    if not root then
        return 0
    end
    local commits = M.repo_log_commit_count(root, vcs)
    if commits <= 0 then
        return 0
    end
    return commits * 2 - 1
end

function M.repo_log_commit_count(root, vcs)
    if not root then
        return 0
    end
    local args
    if vcs == "git" then
        args = { "git", "rev-list", "--count", "HEAD" }
    elseif vcs == "hg" then
        args = { "hg", "log", "--color", "never", "-T", "{node}\n" }
    else
        args = {
            "jj",
            "log",
            "--no-pager",
            "--color=never",
            "-T",
            "change_id.short()",
        }
    end
    local text = output(args, root)
    if vcs == "git" then
        return tonumber(vim.trim(text)) or 0
    end
    local count = 0
    for line in vim.gsplit(text, "\n", { plain = true }) do
        if vim.trim(line) ~= "" then
            count = count + 1
        end
    end
    return count
end

local function row_request(first_row, count)
    local commit_index = math.floor((first_row + 1) / 2)
    local drop = first_row % 2 == 0 and 1 or 0
    local needed = math.floor((count + drop + 1) / 2)
    return commit_index, drop, needed
end

function M.repo_log_rows(vcs, style, indent, first_row, count, child_map)
    if first_row < 1 or count < 1 then
        return {}, false
    end
    local probe = vim.fn.getcwd() .. "/__diff_explorer_probe__"
    local root = M.root(probe, vcs)
    if not root then
        return {}, false
    end
    local commit_index, drop, needed = row_request(first_row, count)
    local entries = graph_entries(
        root,
        vcs,
        nil,
        nil,
        style,
        indent,
        commit_index,
        needed,
        child_map
    )
    local selected = {}
    for index = drop + 1, math.min(drop + count, #entries) do
        selected[#selected + 1] = entries[index]
    end
    local total_rows = M.repo_log_total_rows(vcs)
    local has_more = first_row + #selected - 1 < total_rows
    return selected, has_more
end

function M.prefetch_repo_log_rows(
    vcs,
    style,
    indent,
    first_row,
    count,
    child_map,
    on_done
)
    if first_row < 1 or count < 1 then
        vim.schedule(function()
            on_done({}, nil)
        end)
        return
    end
    local probe = vim.fn.getcwd() .. "/__diff_explorer_probe__"
    local root = M.root(probe, vcs)
    if not root then
        vim.schedule(function()
            on_done({}, nil)
        end)
        return
    end
    local commit_index, drop, needed = row_request(first_row, count)
    local start = commit_index > 1 and commit_index - 1 or 1
    local wanted = needed + (commit_index > 1 and 2 or 1)

    if vcs ~= "git" then
        vim.schedule(function()
            local entries =
                M.repo_log_rows(vcs, style, indent, first_row, count, child_map)
            on_done(entries, nil)
        end)
        return
    end

    vim.system(
        git_log_args(nil, start, wanted),
        { cwd = root, text = true },
        function(obj)
            vim.schedule(function()
                if obj.code ~= 0 then
                    on_done(nil, "git log exited with " .. tostring(obj.code))
                    return
                end
                local commits = parse_git_commits(obj.stdout)
                local entries = entries_from_commits(
                    commits,
                    root,
                    vcs,
                    nil,
                    nil,
                    style,
                    commit_index,
                    needed,
                    child_map
                )
                local selected = {}
                for index = drop + 1, math.min(drop + count, #entries) do
                    selected[#selected + 1] = entries[index]
                end
                on_done(selected, nil)
            end)
        end
    )
end

function M.commit_body(rev, vcs)
    if not rev or not rev:match "^%w+$" then
        return ""
    end
    local probe = vim.fn.getcwd() .. "/__diff_explorer_probe__"
    local root = M.root(probe, vcs)
    if not root then
        return ""
    end
    local text
    if vcs == "git" then
        text = output({ "git", "show", "-s", "--format=%B", rev }, root)
    elseif vcs == "hg" then
        text = output({ "hg", "log", "-r", rev, "-T", "{desc}\n" }, root)
    else
        text = output({
            "jj",
            "log",
            "--no-pager",
            "--color=never",
            "-r",
            rev,
            "-T",
            "description",
        }, root)
    end
    local cleaned = (text or ""):gsub("\n+$", "")
    return cleaned
end

function M.log_graph(file, vcs, style, indent)
    local rel = M.relative(file, vcs)
    local root = M.root(file, vcs)
    if not rel or not root then
        return {}
    end
    return graph_entries(root, vcs, rel, file, style, indent)
end

function M.repo_log_graph(vcs, style, indent)
    local probe = vim.fn.getcwd() .. "/__diff_explorer_probe__"
    local root = M.root(probe, vcs)
    if not root then
        return {}
    end
    return graph_entries(root, vcs, nil, nil, style, indent)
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
