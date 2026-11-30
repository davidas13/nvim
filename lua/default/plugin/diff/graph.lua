-- Lane-based commit graph adapted from isakbm/gitgraph.nvim (MIT).
-- The original algorithm assigns commits to lanes from parent links, then
-- draws connectors between lanes. This module keeps the lane model but drops
-- the plugin buffer and hook layer so Diff can own the panel.

local glyphs = require "default.plugin.diff.glyphs"

local M = {}

local EXTRA = {
    unicode = {
        node = "●",
        node_end = "○",
        merge = "◉",
        merge_end = "◉",
        corner_rd = "╭",
        corner_ld = "╮",
        corner_lu = "╯",
        corner_ru = "╰",
        tee_up = "┴",
        tee_down = "┬",
        tee_right = "┤",
        tee_left = "├",
        cross = "┼",
    },
    ascii = {
        node = "*",
        node_end = "*",
        merge = "M",
        merge_end = "M",
        corner_rd = "╭",
        corner_ld = "╮",
        corner_lu = "╯",
        corner_ru = "╰",
        tee_up = "┴",
        tee_down = "┬",
        tee_right = "┤",
        tee_left = "├",
        cross = "┼",
    },
}

local function symbols(style)
    local glyph = require("default.plugin.diff.glyphs").get(style)
    local connector = style == "ascii"
            and require("default.plugin.diff.glyphs").get "unicode"
        or glyph
    local extra = EXTRA[style] or EXTRA.unicode
    return {
        vertical = connector.vertical,
        horizontal = connector.dash,
        node = extra.node,
        node_end = extra.node_end or extra.node,
        merge = extra.merge,
        merge_end = extra.merge_end or extra.merge,
        [10] = extra.corner_lu,
        [9] = extra.corner_ld,
        [6] = extra.corner_ru,
        [5] = extra.corner_rd,
        [14] = extra.tee_up,
        [13] = extra.tee_down,
        [11] = extra.tee_right,
        [7] = extra.tee_left,
        [15] = extra.cross,
    }
end

local function propagate(cells)
    local out = {}
    for _, cell in ipairs(cells) do
        if cell.commit then
            out[#out + 1] = { commit = cell.commit }
        else
            out[#out + 1] = { connector = " " }
        end
    end
    return out
end

local function find(cells, hash, start)
    for i = start or 1, #cells, 2 do
        local cell = cells[i]
        if cell.commit and cell.commit.hash == hash then
            return i
        end
    end
end

local function vacant(cells, start)
    for i = start or 1, #cells, 2 do
        if cells[i].connector == " " then
            return i
        end
    end
    return #cells + 1
end

local function commit_row(commit, previous)
    local cells = previous and propagate(previous.cells) or {}
    local j = previous and find(cells, commit.hash)
    if not j then
        j = vacant(cells)
        cells[j + 1] = { connector = " " }
    end
    cells[j] = { commit = commit, is_commit = true }
    for k = j + 2, #cells, 2 do
        if cells[k].commit and cells[k].commit.hash == commit.hash then
            cells[k] = { connector = " " }
        end
    end
    commit.j = j
    return { cells = cells, commit = commit }, j
end

local function reserve_remainder(
    cells,
    current_cells,
    location,
    commits,
    parents
)
    for _, parent_hash in ipairs(parents) do
        local j = find(current_cells, parent_hash, location + 2)
        if not j then
            j = vacant(cells, location + 2)
            cells[j + 1] = { connector = " " }
        end
        if commits[parent_hash] then
            cells[j] = { commit = commits[parent_hash], emphasis = true }
        end
    end
end

local function connector_row(commits, current, location, next_commit)
    local cells = propagate(current.cells)
    local parents = current.commit.parents
    if #parents == 0 then
        return { cells = cells }
    end

    local tracker
    if next_commit then
        for _, cell in ipairs(cells) do
            if cell.commit and cell.commit.hash == next_commit.hash then
                tracker = cell
                break
            end
        end
    end

    local next_p_idx
    if tracker and next_commit then
        for index, parent_hash in ipairs(parents) do
            if parent_hash == next_commit.hash then
                next_p_idx = index
                break
            end
        end
    end

    if next_p_idx then
        if #parents == 1 then
            cells[location] = { commit = commits[parents[1]], emphasis = true }
        else
            cells[location] = { connector = " " }
            if tracker then
                tracker.emphasis = true
            end
            local rem_parents = {}
            for index, parent_hash in ipairs(parents) do
                if index ~= next_p_idx then
                    table.insert(rem_parents, parent_hash)
                end
            end
            reserve_remainder(
                cells,
                current.cells,
                location,
                commits,
                rem_parents
            )
            if tracker and cells[location].connector == " " then
                cells[location] = { commit = tracker.commit, emphasis = true }
                tracker.emphasis = false
            end
        end
    else
        cells[location] = { commit = commits[parents[1]], emphasis = true }
        local rem_parents = {}
        for index = 2, #parents do
            table.insert(rem_parents, parents[index])
        end
        reserve_remainder(cells, current.cells, location, commits, rem_parents)
    end

    return { cells = cells }
end

local function cell_hash(cell)
    return cell and cell.commit and cell.commit.hash
end

local function mark_pipes(graph, sym)
    for i = 2, #graph - 1 do
        local row, below = graph[i], graph[i + 1]
        local emphasized = 0
        for _, cell in ipairs(row.cells) do
            if cell.commit and cell.emphasis then
                emphasized = emphasized + 1
            end
        end
        for j = 1, #row.cells, 2 do
            local cell = row.cells[j]
            local this_hash, below_hash =
                cell_hash(cell), cell_hash(below.cells[j])
            if not cell.is_commit and not cell.connector then
                local ignore = emphasized > 1 and cell.emphasis
                if not ignore and this_hash and this_hash == below_hash then
                    local first_repeat
                    for k = 1, #row.cells, 2 do
                        local other = row.cells[k]
                        if
                            k ~= j
                            and not other.connector
                            and cell_hash(other) == this_hash
                        then
                            first_repeat = k
                            break
                        end
                    end
                    if not first_repeat then
                        cell.connector = sym.vertical
                    elseif
                        cell_hash(below.cells[first_repeat])
                        == cell_hash(row.cells[first_repeat])
                    then
                        cell.connector = sym.vertical
                    end
                end
            end
        end

        local last = graph[#graph]
        for j = 1, #last.cells, 2 do
            local cell = last.cells[j]
            if cell.commit and not cell.is_commit then
                cell.connector = sym.vertical
            end
        end

        local intervals = {}
        for j = 1, #row.cells, 2 do
            local cell = row.cells[j]
            local next_cell = below.cells[j]
            if
                not cell.connector
                and (not next_cell or next_cell.connector == " ")
            then
                local hash = cell_hash(cell)
                for k = 1, j, 2 do
                    if cell_hash(row.cells[k]) == hash then
                        if k < j then
                            table.insert(intervals, { start = k, stop = j })
                        end
                        break
                    end
                end
            end
        end
        local low, high
        for j = 1, #row.cells, 2 do
            if row.cells[j].emphasis then
                low = low and math.min(low, j) or j
                high = high and math.max(high, j) or j
            end
        end
        if low and high and high > low then
            table.insert(intervals, { start = low, stop = high })
        end
        if i % 2 == 0 then
            for _, interval in ipairs(intervals) do
                for j = interval.start + 1, interval.stop - 1 do
                    if row.cells[j].connector == " " then
                        row.cells[j].connector = sym.horizontal
                    end
                end
            end
        end
    end
end

local function mark_connectors(graph, sym)
    for i = 2, #graph - 1, 2 do
        local row, above, below = graph[i], graph[i - 1], graph[i + 1]
        for j = 1, #row.cells, 2 do
            local cell = row.cells[j]
            if cell.commit and not cell.connector then
                local left = row.cells[j - 1]
                local right = row.cells[j + 1]
                local up = above.cells[j]
                local down = below.cells[j]
                local mask = 0
                if left and (left.connector ~= " " or left.commit) then
                    mask = mask + 8
                end
                if right and (right.connector ~= " " or right.commit) then
                    mask = mask + 4
                end
                if up and (up.connector ~= " " or up.commit) then
                    mask = mask + 2
                end
                if down and (down.connector ~= " " or down.commit) then
                    mask = mask + 1
                end
                cell.connector = sym[mask] or sym.vertical
            end
        end
    end
end

function M.build(raw_commits, style, child_map)
    local sym = symbols(style)
    local commits = {}
    for _, commit in ipairs(raw_commits) do
        commits[commit.hash] = commit
        commit.children = {}
    end
    for _, commit in ipairs(raw_commits) do
        for _, parent in ipairs(commit.parents) do
            if commits[parent] then
                table.insert(commits[parent].children, commit.hash)
            else
                commits[parent] = {
                    hash = parent,
                    parents = {},
                    children = { commit.hash },
                }
            end
        end
    end
    for hash, children in pairs(child_map or {}) do
        local entry = commits[hash]
        if not entry then
            entry = { hash = hash, parents = {}, children = {} }
            commits[hash] = entry
        end
        for _, child in ipairs(children) do
            local seen = false
            for _, existing in ipairs(entry.children) do
                if existing == child then
                    seen = true
                    break
                end
            end
            if not seen then
                table.insert(entry.children, child)
            end
        end
    end
    local graph = {}
    for index, commit in ipairs(raw_commits) do
        local row, location = commit_row(commit, graph[#graph])
        table.insert(graph, row)
        table.insert(
            graph,
            connector_row(commits, row, location, raw_commits[index + 1])
        )
    end
    graph[#graph] = nil
    mark_pipes(graph, sym)
    mark_connectors(graph, sym)
    local rows = {}
    for index, row in ipairs(graph) do
        local cells, spans = {}, {}
        local offset = 0
        for cell_index, cell in ipairs(row.cells) do
            local symbol = cell.connector
            if not symbol then
                local merge = #cell.commit.parents > 1
                local last = #cell.commit.children == 0
                if merge then
                    symbol = last and sym.merge_end or sym.merge
                else
                    symbol = last and sym.node_end or sym.node
                end
            end
            table.insert(cells, symbol)
            if symbol ~= " " then
                local lane = math.ceil(cell_index / 2)
                if symbol == sym.horizontal then
                    for k = cell_index + 1, #row.cells, 2 do
                        if row.cells[k].commit then
                            lane = math.ceil(k / 2)
                            break
                        end
                    end
                end
                table.insert(spans, {
                    start = offset,
                    stop = offset + #symbol,
                    hl = glyphs.branch_hl(lane),
                })
            end
            offset = offset + #symbol
        end
        table.insert(rows, {
            graph = table.concat(cells),
            graph_style = style,
            highlights = spans,
            cells_count = #cells,
            commit = row.commit,
            connector = not row.commit,
            row = index,
        })
    end
    return rows
end

local FIELDS = {
    { key = "hash", hl = "DiffLogHash" },
    { key = "date", hl = "DiffLogTimestamp" },
    { key = "author", hl = "DiffLogAuthor" },
    { key = "branch_name", hl = "DiffLogBranchName" },
    { key = "tag", hl = "DiffLogTag" },
}

local function field_values(commit)
    local values = { hash = commit.hash }
    if commit.date and commit.date ~= "" then
        values.date = commit.date
    end
    if commit.author and commit.author ~= "" then
        values.author = commit.author
    end
    local branches = {}
    for _, name in ipairs(commit.branch_names or {}) do
        table.insert(branches, name)
    end
    if #branches > 0 then
        values.branch_name = "(" .. table.concat(branches, " | ") .. ")"
    end
    local tags = {}
    for _, tag in ipairs(commit.tags or {}) do
        table.insert(tags, tag)
    end
    if #tags > 0 then
        values.tag = "(" .. table.concat(tags, " | ") .. ")"
    end
    return values
end

function M.render(raw_commits, style, child_map)
    local graph = M.build(raw_commits, style, child_map)
    local width = 0
    for _, row in ipairs(graph) do
        width = math.max(width, row.cells_count)
    end
    local padding = width + 2
    local rendered = {}
    local previous
    for _, row in ipairs(graph) do
        local commit = row.commit or previous
        local highlights = vim.list_extend({}, row.highlights or {})
        local parts = { row.graph }
        local offset = #row.graph + 1
        if row.commit then
            previous = row.commit
            local values = field_values(row.commit)
            local is_head = false
            for _, name in ipairs(row.commit.branch_names or {}) do
                if name:match "HEAD %->" then
                    is_head = true
                    break
                end
            end
            local pad_size = padding - row.cells_count
            if is_head then
                pad_size = pad_size - 2
            end
            local pad = string.rep(" ", math.max(0, pad_size))
            table.insert(parts, pad)
            offset = offset + #pad + 1
            if is_head then
                table.insert(parts, "*")
                offset = offset + 2
            end
            for _, field in ipairs(FIELDS) do
                local value = values[field.key]
                if value then
                    table.insert(parts, value)
                    table.insert(highlights, {
                        start = offset,
                        stop = offset + #value,
                        hl = field.hl,
                    })
                    offset = offset + #value + 1
                end
            end
        else
            local pad = string.rep(" ", math.max(0, padding - row.cells_count))
            local gap = string.rep(" ", 7)
            table.insert(parts, pad)
            table.insert(parts, gap)
            offset = offset + #pad + 1 + #gap + 1
            local msg = commit and commit.msg or ""
            if msg ~= "" then
                table.insert(parts, msg)
                table.insert(highlights, {
                    start = offset,
                    stop = offset + #msg,
                    hl = "DiffLogMessage",
                })
            end
        end
        table.insert(rendered, {
            label = table.concat(parts, " "),
            graph = row.graph,
            graph_style = style,
            highlights = highlights,
            rev = commit and commit.hash,
            full = commit and commit.full,
            desc = commit and commit.msg or "",
            date = commit and commit.date or "",
            author = commit and commit.author or "",
            branch_names = commit and commit.branch_names or {},
            tags = commit and commit.tags or {},
            parents = commit and commit.parents or {},
            row_role = row.commit and "metadata" or "message",
            kind = "commit",
        })
    end
    return rendered
end

return M
