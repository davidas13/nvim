-- Buffer-local maps for the vcssigns backends, installed on VCS attach.

local blame = require "default.plugin.vcssigns.blame"
local nav = require "default.plugin.vcssigns.nav"
local preview = require "default.plugin.vcssigns.preview"
local signs = require "default.plugin.vcssigns.signs"
local word = require "default.plugin.vcssigns.word"

return function(bufnr, name, backend)
    local function map(mode, lhs, rhs, desc)
        vim.keymap.set(mode, lhs, rhs, { buffer = bufnr, desc = desc })
    end

    local function report(err)
        if err then
            vim.notify("vcssigns: " .. err, vim.log.levels.ERROR)
        end
    end

    local function refresh_state()
        blame.clear_cache(bufnr)
        backend.invalidate(bufnr)
        signs.schedule(bufnr, backend)
        word.schedule(bufnr, backend)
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
            refresh_state()
        end
    end

    local function reset(range)
        return function()
            local top, bot = range()
            report(backend.reset_selection(bufnr, top, bot))
            refresh_state()
        end
    end

    local cursor = function()
        local line = vim.fn.line "."
        return line, line
    end
    local visual = function()
        return vim.fn.line ".", vim.fn.line "v"
    end

    local function jump(direction)
        return function()
            if vim.wo.diff then
                vim.cmd.normal {
                    direction == "next" and "]c" or "[c",
                    bang = true,
                }
            else
                nav.nav_hunk(bufnr, backend, direction)
            end
        end
    end

    map("n", "]c", jump "next", "Next Hunk")
    map("n", "[c", jump "prev", "Previous Hunk")
    map({ "o", "x" }, "gih", function()
        nav.select_hunk(bufnr, backend)
    end, "Select Hunk")

    map("n", "<leader>thb", function()
        blame.toggle(bufnr, backend, name)
    end, "Toggle Line Blame")
    map("n", "<leader>thw", function()
        word.toggle(bufnr, backend)
    end, "Toggle Word Diff")

    local visible = true
    map("n", "<leader>tG", function()
        visible = not visible
        if visible then
            signs.refresh(bufnr, backend)
        else
            signs.clear(bufnr)
        end
    end, "Toggle Signs")

    map("n", "<leader>ghp", function()
        preview.preview_hunk(bufnr, backend)
    end, "Preview Hunk")
    map("n", "<leader>ghb", function()
        blame.blame_line(bufnr, backend, name)
    end, "Blame Line")

    map("n", "<leader>ghs", stage(cursor), "Stage Hunk")
    map("v", "<leader>ghs", stage(visual), "Stage Hunk")
    map("n", "<leader>ghr", reset(cursor), "Reset Hunk")
    map("v", "<leader>ghr", reset(visual), "Reset Hunk")

    local function stage_all()
        return function()
            local message
            if name ~= "git" then
                local answer = vim.ui.input { prompt = "Commit message: " }
                if answer == nil or (name == "hg" and answer == "") then
                    return
                end
                message = answer
            end
            report(backend.stage_buffer(bufnr, message))
            refresh_state()
        end
    end

    map("n", "<leader>ghS", stage_all(), "Stage Buffer")
    map("n", "<leader>ghR", function()
        report(backend.reset_buffer(bufnr))
        refresh_state()
    end, "Reset Buffer")

    map("n", "<leader>gh<space>", function()
        vim.cmd "VcsSigns refresh"
    end, "Refresh Buffer")
end
