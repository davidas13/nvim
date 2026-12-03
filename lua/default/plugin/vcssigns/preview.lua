-- Hunk preview for the three backends.

local float = require "default.plugin.vcssigns.float"
local nav = require "default.plugin.vcssigns.nav"

local M = {}

local function lines_of(h)
    local out = {
        ("@@ -%d,%d +%d,%d @@"):format(
            h.removed.start,
            h.removed.count,
            h.added.start,
            h.added.count
        ),
    }
    for _, line in ipairs(h.removed.lines) do
        out[#out + 1] = "-" .. line
    end
    for _, line in ipairs(h.added.lines) do
        out[#out + 1] = "+" .. line
    end
    return out
end

--- @param bufnr integer
--- @param backend table
--- @return integer? window
function M.preview_hunk(bufnr, backend)
    local h = nav.hunk_at_cursor(bufnr, backend)
    if not h then
        vim.notify("vcssigns: no hunk at the cursor", vim.log.levels.INFO)
        return
    end

    return float.open(lines_of(h), "diff")
end

return M
