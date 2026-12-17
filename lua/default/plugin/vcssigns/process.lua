-- Process execution shared by the git, hg, and jj backends.

local M = {}

--- @param args string[]
--- @param input? string
--- @return boolean ok
--- @return string[] output Error lines when the command fails
function M.run(args, input)
    -- Ctrl-C interrupts the wait and raises, which would surface as a Lua
    -- callback error from the timer that refreshed the signs.
    local ok, result = pcall(function()
        return vim.system(args, { text = true, stdin = input }):wait()
    end)
    if not ok then
        return false, { tostring(result) }
    end
    local out = vim.split(result.stdout or "", "\n")
    if out[#out] == "" then
        table.remove(out)
    end
    if result.code == 0 then
        return true, out
    end
    -- Failures explain themselves on stderr, which git apply uses.
    local err = vim.split(result.stderr or "", "\n", { trimempty = true })
    if #err > 0 then
        return false, err
    end
    return false, out
end

return M
