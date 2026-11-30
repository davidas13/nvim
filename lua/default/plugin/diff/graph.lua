-- Lane-based commit graph adapted from isakbm/gitgraph.nvim (MIT).
-- The original algorithm assigns commits to lanes from parent links, then
-- draws connectors between lanes. This module keeps the lane model but drops
-- the plugin buffer and hook layer so Diff can own the panel.

local M = {}

local EXTRA = {
    unicode = {
        node = "*",
        merge = "M",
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
        merge = "M",
        corner_rd = "+",
        corner_ld = "+",
        corner_lu = "+",
        corner_ru = "+",
        tee_up = "+",
        tee_down = "+",
        tee_right = "+",
        tee_left = "+",
        cross = "+",
    },
}

local function symbols(style)
    local glyph = require("default.plugin.diff.glyphs").get(style)
    local extra = EXTRA[style] or EXTRA.unicode
    return {
        vertical = glyph.vertical,
        horizontal = glyph.dash,
        node = extra.node,
        merge = extra.merge,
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

local function connector_row(commits, current, location)
    local cells = propagate(current.cells)
    local parents = current.commit.parents
    if #parents == 0 then
        return { cells = cells }
    end
    cells[location] = { commit = commits[parents[1]], emphasis = true }
    for index = 2, #parents do
        local parent = commits[parents[index]]
        if parent then
            local j = find(cells, parent.hash, location + 2)
            if not j then
                j = vacant(cells, location + 2)
                cells[j + 1] = { connector = " " }
            end
            cells[j] = { commit = parent, emphasis = true }
        end
    end
    return { cells = cells }
end

local function mark_pipes(graph, sym)
    for i = 2, #graph - 1 do
        local row, below = graph[i], graph[i + 1]
        local low, high
        for j = 1, #row.cells, 2 do
            local cell = row.cells[j]
            if cell.commit and not cell.is_commit and not cell.connector then
                if
                    below
                    and below.cells[j].commit
                    and below.cells[j].commit.hash == cell.commit.hash
                then
                    cell.connector = sym.vertical
                end
                low = low and math.min(low, j) or j
                high = high and math.max(high, j) or j
            end
        end
        if i % 2 == 0 and low and high and high > low then
            for j = low + 1, high - 1 do
                if row.cells[j].connector == " " then
                    row.cells[j].connector = sym.horizontal
                end
            end
        end
    end
    local last = graph[#graph]
    if last then
        for j = 1, #last.cells, 2 do
            local cell = last.cells[j]
            if cell.commit and not cell.is_commit and not cell.connector then
                cell.connector = sym.vertical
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

function M.build(raw_commits, style)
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
    local graph = {}
    for _, commit in ipairs(raw_commits) do
        local row, location = commit_row(commit, graph[#graph])
        table.insert(graph, row)
        table.insert(graph, connector_row(commits, row, location))
    end
    graph[#graph] = nil
    mark_pipes(graph, sym)
    mark_connectors(graph, sym)
    local rows = {}
    for index, row in ipairs(graph) do
        local cells = {}
        for _, cell in ipairs(row.cells) do
            local symbol = cell.connector
                or (#cell.commit.parents > 1 and sym.merge or sym.node)
            table.insert(cells, symbol)
        end
        table.insert(rows, {
            graph = table.concat(cells),
            graph_style = style,
            commit = row.commit,
            connector = not row.commit,
            row = index,
        })
    end
    return rows
end

return M
