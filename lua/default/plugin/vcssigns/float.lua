-- Small scratch window shared by the hunk preview and blame popups.

local M = {}

--- @param lines string[]
--- @param filetype? string
--- @return integer window
function M.open(lines, filetype)
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    if filetype then
        vim.bo[buf].filetype = filetype
    end
    vim.bo[buf].modifiable = false

    local width = 0
    for _, line in ipairs(lines) do
        width = math.max(width, #line)
    end
    local win = vim.api.nvim_open_win(buf, false, {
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
    end, { buffer = buf, nowait = true })
    vim.api.nvim_create_autocmd("BufLeave", {
        buffer = buf,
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
