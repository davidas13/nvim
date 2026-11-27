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
    if char == glyph.vertical or char == glyph.dash then
        return "Statement"
    elseif char == glyph.branch or char == glyph.open then
        return "Type"
    elseif char == glyph.last or char == glyph.close then
        return "Comment"
    end
    return nil
end

return M
