-- Line endings for backends whose commits are made by writing a file.
-- Buffer lines and diff input have no trailing CR; files with dos format
-- need one on every line when they go back to disk.

local M = {}

--- @param lines string[]
--- @param dos boolean
--- @return string[]
function M.strip(lines, dos)
    if not dos then
        return lines
    end
    local out = vim.deepcopy(lines)
    for i, line in ipairs(out) do
        out[i] = line:gsub("\r$", "")
    end
    return out
end

--- @param lines string[]
--- @param dos boolean
--- @return string[]
function M.add(lines, dos)
    if not dos then
        return lines
    end
    local out = {}
    for _, line in ipairs(lines) do
        if line:sub(-1) == "\r" then
            out[#out + 1] = line
        else
            out[#out + 1] = line .. "\r"
        end
    end
    return out
end

return M
