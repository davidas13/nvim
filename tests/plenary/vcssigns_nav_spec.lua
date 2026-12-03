local vcssigns = require "default.plugin.vcssigns"
local nav = require "default.plugin.vcssigns.nav"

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

describe("vcssigns hunk navigation", function()
    local dir, bufnr, backend

    before_each(function()
        dir, bufnr = scratch { "keep", "a", "b", "keep2", "c", "keep3" }
        vim.api.nvim_buf_set_lines(
            bufnr,
            0,
            -1,
            false,
            { "keep", "A", "b", "keep2", "C", "keep3" }
        )
        backend = vcssigns.state(bufnr)
    end)

    after_each(function()
        vim.cmd "enew"
        vim.api.nvim_buf_delete(bufnr, { force = true })
        vim.fn.delete(dir, "rf")
    end)

    local function row()
        return vim.api.nvim_win_get_cursor(0)[1]
    end

    it("should move to the next hunk and wraps when hunks exist", function()
        vim.api.nvim_win_set_cursor(0, { 1, 0 })

        nav.nav_hunk(bufnr, backend, "next")
        assert.are.equal(2, row(), "the first change is on line two")

        nav.nav_hunk(bufnr, backend, "next")
        assert.are.equal(5, row(), "the second change is on line five")

        nav.nav_hunk(bufnr, backend, "next")
        assert.are.equal(2, row(), "the next hunk wraps to the first")
    end)

    it("should move to the previous hunk and wraps when hunks exist", function()
        vim.api.nvim_win_set_cursor(0, { 6, 0 })

        nav.nav_hunk(bufnr, backend, "prev")
        assert.are.equal(5, row(), "the last change is on line five")

        nav.nav_hunk(bufnr, backend, "prev")
        assert.are.equal(2, row(), "the first change is on line two")

        nav.nav_hunk(bufnr, backend, "prev")
        assert.are.equal(5, row(), "the previous hunk wraps to the last")
    end)

    it("should selects the hunk under the cursor when hunks exist", function()
        vim.api.nvim_win_set_cursor(0, { 5, 0 })

        nav.select_hunk(bufnr, backend)

        assert.are.equal(
            4,
            vim.api.nvim_buf_get_mark(bufnr, "<")[1],
            "the zero based selection starts at the hunk"
        )
        assert.are.equal(
            4,
            vim.api.nvim_buf_get_mark(bufnr, ">")[1],
            "the zero based selection ends at the hunk"
        )
    end)
end)
