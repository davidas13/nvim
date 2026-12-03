local git = require "default.plugin.vcssigns.git"

local function system(args)
    local result = vim.system(args, { text = true }):wait()
    assert.are.equal(0, result.code, result.stderr)
end

-- The stored bytes carry the CR of a CRLF file, so the read skips the
-- text translation that would drop it.
local function index(dir)
    local result = vim.system(
        { "git", "-C", dir, "show", ":f.txt" },
        { text = false }
    )
        :wait()
    local out = vim.split(result.stdout or "", "\n")
    if out[#out] == "" then
        table.remove(out)
    end
    return out
end

local function scratch(lines, dos)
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
    vim.cmd("noautocmd edit! " .. dir .. "/f.txt")
    local bufnr = vim.api.nvim_get_current_buf()
    if dos then
        vim.bo[bufnr].fileformat = "dos"
    end
    return dir, bufnr
end

local function set_lines(bufnr, lines)
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
end

describe("vcssigns git backend", function()
    local dir, bufnr

    before_each(function()
        dir, bufnr = scratch { "keep", "a", "b", "keep2", "c", "keep3" }
    end)

    after_each(function()
        vim.cmd "noautocmd enew"
        vim.api.nvim_buf_delete(bufnr, { force = true })
        vim.fn.delete(dir, "rf")
    end)

    it(
        "should stage only the selected line into the index when staged in git",
        function()
            set_lines(bufnr, { "keep", "A", "B", "keep2", "C", "keep3" })

            local err = git.stage_selection(bufnr, 3, 3)

            assert.is_nil(err, "stage should not fail")
            assert.are.same(
                { "keep", "a", "B", "keep2", "c", "keep3" },
                index(dir),
                "index holds the staged line"
            )
        end
    )

    it(
        "should stage an inserted line at the selected position when staged in git",
        function()
            set_lines(bufnr, { "keep", "a", "new", "b", "keep2", "c", "keep3" })

            local err = git.stage_selection(bufnr, 3, 3)

            assert.is_nil(err, "stage should not fail")
            assert.are.same(
                { "keep", "a", "new", "b", "keep2", "c", "keep3" },
                index(dir),
                "index holds the inserted line"
            )
        end
    )

    it(
        "should stage a line inserted before the first line when staged in git",
        function()
            set_lines(bufnr, { "N", "a", "b", "keep2", "c", "keep3" })

            local err = git.stage_selection(bufnr, 1, 1)

            assert.is_nil(err, "stage should not fail")
            assert.are.same(
                { "N", "a", "b", "keep2", "c", "keep3" },
                index(dir),
                "index holds the leading insert"
            )
        end
    )

    it("should stage a deletion when the range touches its anchor", function()
        set_lines(bufnr, { "keep", "a", "keep2", "c", "keep3" })

        local err = git.stage_selection(bufnr, 2, 2)

        assert.is_nil(err, "stage should not fail")
        assert.are.same(
            { "keep", "a", "keep2", "c", "keep3" },
            index(dir),
            "index drops the deleted line"
        )
    end)

    it(
        "should restore only the selected lines in the buffer when staged in git",
        function()
            local original = { "keep", "a", "b", "keep2", "c", "keep3" }
            set_lines(bufnr, { "keep", "A", "B", "keep2", "C", "keep3" })

            local err = git.reset_selection(bufnr, 3, 3)

            assert.is_nil(err, "reset should not fail")
            assert.are.same(
                { "keep", "A", "b", "keep2", "C", "keep3" },
                vim.api.nvim_buf_get_lines(bufnr, 0, -1, false),
                "buffer holds the reset line"
            )
            assert.are.same(original, index(dir), "index is untouched by reset")
        end
    )

    it("should drop an inserted line when reset", function()
        set_lines(
            bufnr,
            { "keep", "a", "inserted", "b", "keep2", "c", "keep3" }
        )

        local err = git.reset_selection(bufnr, 3, 3)

        assert.is_nil(err, "reset should not fail")
        assert.are.same(
            { "keep", "a", "b", "keep2", "c", "keep3" },
            vim.api.nvim_buf_get_lines(bufnr, 0, -1, false),
            "buffer drops the inserted line"
        )
    end)

    it("should restore a deleted line when reset", function()
        set_lines(bufnr, { "keep", "a", "keep2", "c", "keep3" })

        local err = git.reset_selection(bufnr, 2, 2)

        assert.is_nil(err, "reset should not fail")
        assert.are.same(
            { "keep", "a", "b", "keep2", "c", "keep3" },
            vim.api.nvim_buf_get_lines(bufnr, 0, -1, false),
            "buffer restores the deleted line"
        )
    end)

    it("should report an empty selection when staged in git", function()
        local err = git.stage_selection(bufnr, 1, 1)

        assert.are.equal(
            "no change in the selected range",
            err,
            "a range away from changes reports no change"
        )
    end)
end)

describe("vcssigns git backend with CRLF", function()
    local dir, bufnr

    before_each(function()
        dir, bufnr = scratch(
            { "keep\r", "a\r", "b\r", "keep2\r", "c\r", "keep3\r" },
            true
        )
    end)

    after_each(function()
        vim.cmd "noautocmd enew"
        vim.api.nvim_buf_delete(bufnr, { force = true })
        vim.fn.delete(dir, "rf")
    end)

    it("should keep one CR per line in the index when staged in git", function()
        set_lines(bufnr, { "keep", "a", "B", "keep2", "c", "keep3" })

        local err = git.stage_selection(bufnr, 3, 3)

        assert.is_nil(err, "stage should not fail")
        assert.are.same(
            { "keep\r", "a\r", "B\r", "keep2\r", "c\r", "keep3\r" },
            index(dir),
            "index keeps one CR per line"
        )
    end)
end)
