local M = {}

local SETS = {
    unicode = {
        branch = "├",
        last = "└",
        vertical = "│",
        dash = "─",
        node = "•",
    },
    ascii = {
        branch = "+",
        last = "`",
        vertical = "|",
        dash = "-",
        node = "*",
    },
}

function M.get(style)
    return SETS[style] or SETS.unicode
end

return M
