-- Buffer-local maps for the vcssigns backends, installed on VCS attach.

return function(bufnr, name, backend)
    local function map(mode, lhs, rhs, desc)
        vim.keymap.set(mode, lhs, rhs, { buffer = bufnr, desc = desc })
    end

    local function report(err)
        if err then
            vim.notify("vcssigns: " .. err, vim.log.levels.ERROR)
        end
    end

    local function stage(range)
        return function()
            local top, bot = range()
            local message
            if name ~= "git" then
                local answer = vim.ui.input { prompt = "Commit message: " }
                if answer == nil or (name == "hg" and answer == "") then
                    return
                end
                message = answer
            end
            report(backend.stage_selection(bufnr, top, bot, message))
        end
    end

    local function reset(range)
        return function()
            local top, bot = range()
            report(backend.reset_selection(bufnr, top, bot))
        end
    end

    local cursor = function()
        local line = vim.fn.line "."
        return line, line
    end
    local visual = function()
        return vim.fn.line ".", vim.fn.line "v"
    end

    map("n", "<leader>ghs", stage(cursor), "Stage Hunk")
    map("v", "<leader>ghs", stage(visual), "Stage Hunk")
    map("n", "<leader>ghr", reset(cursor), "Reset Hunk")
    map("v", "<leader>ghr", reset(visual), "Reset Hunk")
    map("n", "<leader>gh<space>", function()
        vim.cmd "VcsSigns refresh"
    end, "Refresh Buffer")
end
