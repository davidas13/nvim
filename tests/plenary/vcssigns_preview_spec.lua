local vcssigns = require "default.plugin.vcssigns"
local preview = require "default.plugin.vcssigns.preview"

local function system(args)
    local result = vim.system(args, { text = true }):wait()
    assert.are.equal(0, result.code, result.stderr)
end

local function scratch(lines)
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    system { "git", "init", "-q", dir }
    vim.fn.writefile(lines, dir .. "/f.txt")
    system { "git", "-C", dir, "add", "f.txt" }
    system {
        "git",
        "-C",
        dir,
        "-c",
        "user.email=t@t",
        "-c",
        "user.name=t",
        "commit",
        "-qm",
        "init",
    }
    vim.cmd("edit! " .. dir .. "/f.txt")
    return dir, vim.api.nvim_get_current_buf()
end

describe("vcssigns hunk preview", function()
    local dir, bufnr, win

    before_each(function()
        dir, bufnr = scratch { "keep", "a", "b", "keep2", "c" }
        vim.api.nvim_buf_set_lines(
            bufnr,
            0,
            -1,
            false,
            { "keep", "A", "b", "keep2", "c" }
        )
        vim.api.nvim_win_set_cursor(0, { 2, 0 })
    end)

    after_each(function()
        if win and vim.api.nvim_win_is_valid(win) then
            vim.api.nvim_win_close(win, true)
        end
        win = nil
        vim.cmd "enew"
        vim.api.nvim_buf_delete(bufnr, { force = true })
        vim.fn.delete(dir, "rf")
    end)

    it(
        "should open a diff of the hunk under the cursor when a hunk is under the cursor",
        function()
            win = preview.preview_hunk(bufnr, vcssigns.state(bufnr))

            assert.is_true(
                win ~= nil and vim.api.nvim_win_is_valid(win),
                "a preview window opens"
            )
            local shown = vim.api.nvim_buf_get_lines(
                vim.api.nvim_win_get_buf(win),
                0,
                -1,
                false
            )
            assert.is_true(shown[1]:find("@@ -2,1 +2,1 @@", 1, true) ~= nil)
            assert.are.equal("-a", shown[2], "the removed line")
            assert.are.equal("+A", shown[3], "the added line")
        end
    )

    it("should close the preview when the cursor moves", function()
        win = preview.preview_hunk(bufnr, vcssigns.state(bufnr))

        vim.api.nvim_exec_autocmds("CursorMoved", { buffer = bufnr })

        assert.is_false(
            vim.api.nvim_win_is_valid(win),
            "the preview closes on cursor move"
        )
    end)

    it("should close the previous preview when a new one opens", function()
        local first = preview.preview_hunk(bufnr, vcssigns.state(bufnr))

        win = preview.preview_hunk(bufnr, vcssigns.state(bufnr))

        assert.is_false(
            vim.api.nvim_win_is_valid(first),
            "the first preview closes"
        )
        assert.is_true(
            vim.api.nvim_win_is_valid(win),
            "the second preview stays open"
        )
    end)
end)
