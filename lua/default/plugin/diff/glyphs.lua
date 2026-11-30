local M = {}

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
    if char == "*" or char == "M" then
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
