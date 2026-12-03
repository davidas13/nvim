-- Hunk preview for the three backends.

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

    local lines = lines_of(h)
    local preview = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(preview, 0, -1, false, lines)
    vim.bo[preview].filetype = "diff"
    vim.bo[preview].modifiable = false

    local width = 0
    for _, line in ipairs(lines) do
        width = math.max(width, #line)
    end
    local win = vim.api.nvim_open_win(preview, false, {
        relative = "cursor",
        row = 1,
        col = 0,
        width = math.max(20, math.min(width + 2, 100)),
        height = #lines,
        style = "minimal",
        border = "rounded",
    })

    vim.keymap.set("n", "q", function()
        if vim.api.nvim_win_is_valid(win) then
            vim.api.nvim_win_close(win, true)
        end
    end, { buffer = preview, nowait = true })
    vim.api.nvim_create_autocmd("BufLeave", {
        buffer = preview,
        once = true,
        callback = function()
            if vim.api.nvim_win_is_valid(win) then
                vim.api.nvim_win_close(win, true)
            end
        end,
    })
    return win
end

return M
