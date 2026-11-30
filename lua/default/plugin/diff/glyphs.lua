local M = {}

local BRANCH_COLORS = {
    "#458588",
    "#b16286",
    "#d79921",
    "#98971a",
    "#d5651c",
}

local ITEM_COLORS = {
    DiffLogHash = "#b16286",
    DiffLogTimestamp = "#98971a",
    DiffLogAuthor = "#458588",
    DiffLogBranchName = "#d5651c",
    DiffLogTag = "#d79921",
    DiffLogMessage = "#339921",
}

function M.set_highlights()
    for index, color in ipairs(BRANCH_COLORS) do
        local name = "DiffLogBranch" .. index
        if next(vim.api.nvim_get_hl(0, { name = name })) == nil then
            vim.api.nvim_set_hl(0, name, { fg = color, default = true })
        end
    end
    for name, color in pairs(ITEM_COLORS) do
        if next(vim.api.nvim_get_hl(0, { name = name })) == nil then
            vim.api.nvim_set_hl(0, name, { fg = color, default = true })
        end
    end
end

function M.branch_hl(lane)
    return "DiffLogBranch" .. ((lane - 1) % #BRANCH_COLORS + 1)
end

local SETS = {
    unicode = {
        branch = "├",
        last = "└",
        vertical = "│",
        dash = "─",
        open = "┐",
        close = "┘",
    },
    ascii = {
        branch = "+",
        last = "`",
        vertical = "|",
        dash = "-",
        open = "+",
        close = "+",
    },
}

function M.get(style)
    return SETS[style] or SETS.unicode
end

function M.hl_for(char, style)
    local glyph = M.get(style)
    if
        char == "●"
        or char == "○"
        or char == "◉"
        or char == "*"
        or char == "M"
    then
        return "Identifier"
    elseif char == glyph.vertical or char == glyph.dash or char == "+" then
        return "Statement"
    elseif char == glyph.branch or char == "┬" or char == "┼" then
        return "Type"
    elseif
        char == glyph.last
        or char == glyph.open
        or char == glyph.close
        or char == "╭"
        or char == "╮"
        or char == "╰"
        or char == "╯"
        or char == "┤"
        or char == "┴"
    then
        return "Comment"
    end
    return nil
end

return M
