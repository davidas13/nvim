local vcssigns = require "default.plugin.vcssigns"
local word = require "default.plugin.vcssigns.word"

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

describe("vcssigns word diff", function()
    local dir, bufnr, ns

    before_each(function()
        dir, bufnr = scratch { "keep", "a b c", "tail" }
        ns = vim.api.nvim_create_namespace "vcssigns_words"
        vim.api.nvim_buf_set_lines(
            bufnr,
            0,
            -1,
            false,
            { "keep", "A b c", "tail" }
        )
    end)

    after_each(function()
        word.clear(bufnr)
        vim.cmd "enew"
        vim.api.nvim_buf_delete(bufnr, { force = true })
        vim.fn.delete(dir, "rf")
    end)

    it("should highlight only the changed word when a word changes", function()
        word.toggle(bufnr, vcssigns.state(bufnr))

        local marks =
            vim.api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, { details = true })
        assert.is_true(#marks >= 1, "a changed word is highlighted")
        assert.are.equal(1, marks[1][2], "the mark sits on the changed line")
        assert.are.equal(
            "DiffAdd",
            marks[1][4].hl_group,
            "the mark uses the diff highlight"
        )
        assert.are.equal(
            0,
            marks[1][3],
            "the mark starts at the changed character"
        )

        word.toggle(bufnr, vcssigns.state(bufnr))
        assert.are.equal(
            0,
            #vim.api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, {}),
            "toggling off clears the word marks"
        )
    end)
end)
