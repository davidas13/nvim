local hg = require "default.plugin.vcssigns.hg"

local function system(args)
    local result = vim.system(args, { text = true }):wait()
    assert.are.equal(0, result.code, result.stderr)
end

local function command(args)
    local result = vim.system(args, { text = true }):wait()
    return result.stdout or ""
end

local function lines_of(args)
    local out = vim.split(command(args), "\n")
    if out[#out] == "" then
        table.remove(out)
    end
    return out
end

local function scratch(lines)
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    vim.env.HGUSER = "t"
    vim.env.HGEDITOR = "true"
    system { "hg", "init", dir }
    vim.fn.writefile(lines, dir .. "/f.txt")
    system { "hg", "-R", dir, "add", dir .. "/f.txt" }
    system { "hg", "-R", dir, "commit", "-m", "init" }
    vim.cmd("noautocmd edit! " .. dir .. "/f.txt")
    return dir, vim.api.nvim_get_current_buf()
end

local function worktree_diff(dir)
    return command { "hg", "-R", dir, "diff" }
end

local function read_raw(path)
    local handle = assert(io.open(path, "rb"))
    local content = handle:read "*a"
    handle:close()
    return content
end

-- Plenary runs the specs in one process, so the hg variables are captured
-- before the first scratch and restored after each test.
local hg_env_keys = { "HGUSER", "HGEDITOR" }
local saved_hg_env = {}
for _, key in ipairs(hg_env_keys) do
    saved_hg_env[key] = vim.env[key]
end

local function restore_hg_env()
    for _, key in ipairs(hg_env_keys) do
        vim.env[key] = saved_hg_env[key]
    end
end

describe("vcssigns hg backend", function()
    local dir, bufnr

    before_each(function()
        dir, bufnr = scratch { "keep", "a", "b", "keep2", "c", "keep3" }
    end)

    after_each(function()
        restore_hg_env()
        vim.cmd "noautocmd enew"
        vim.api.nvim_buf_delete(bufnr, { force = true })
        vim.fn.delete(dir, "rf")
    end)

    it("should commit only the selected lines when staged in hg", function()
        local lines = { "keep", "A", "B", "keep2", "C", "keep3" }
        vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)

        local err = hg.stage_selection(bufnr, 3, 3, "staged")

        assert.is_nil(err, "stage should not fail")
        local desc =
            lines_of { "hg", "-R", dir, "log", "-r", "tip", "-T", "{desc}" }
        assert.are.same({ "staged" }, desc, "tip description")
        local diff = worktree_diff(dir)
        assert.is_true(
            diff:find("+A", 1, true) ~= nil,
            "the unselected line A stays in the working copy"
        )
        assert.is_true(
            diff:find("+C", 1, true) ~= nil,
            "the unselected line C stays in the working copy"
        )
        assert.is_nil(
            diff:find("+B", 1, true),
            "the staged line B leaves the working copy"
        )
        assert.are.same(
            lines,
            vim.fn.readfile(dir .. "/f.txt"),
            "disk keeps every line"
        )
    end)

    it("should restore the buffer when hg rejects an empty message", function()
        local lines = { "keep", "A", "B", "keep2", "C", "keep3" }
        vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)

        local err = hg.stage_selection(bufnr, 3, 3, "")

        assert.is_true(err ~= nil and err ~= "", "hg rejects an empty message")
        assert.are.same(
            lines,
            vim.fn.readfile(dir .. "/f.txt"),
            "disk keeps every line"
        )
    end)

    it(
        "should report a failed restore after a committed stage when staged in hg",
        function()
            local lines = { "keep", "A", "B", "keep2", "C", "keep3" }
            vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)

            local real_writefile = vim.fn.writefile
            local writes = 0
            vim.fn.writefile = function(written, written_path)
                writes = writes + 1
                if writes >= 2 then
                    error("disk full", 0)
                end
                return real_writefile(written, written_path)
            end

            local err = hg.stage_selection(bufnr, 3, 3, "staged")

            vim.fn.writefile = real_writefile

            assert.is_true(
                err:find("restore failed", 1, true) ~= nil,
                "error should name the failed restore: " .. tostring(err)
            )
            assert.is_nil(
                err:find("commit failed", 1, true),
                "the commit succeeded, so no commit failure is reported"
            )
            assert.are.same(
                { "keep", "a", "B", "keep2", "c", "keep3" },
                vim.fn.readfile(dir .. "/f.txt"),
                "disk keeps the committed stage"
            )
            assert.are.same(
                lines,
                vim.api.nvim_buf_get_lines(bufnr, 0, -1, false),
                "buffer keeps every line"
            )
        end
    )

    it(
        "should report a failed commit together with a failed restore when staged in hg",
        function()
            local lines = { "keep", "A", "B", "keep2", "C", "keep3" }
            vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)

            local real_writefile = vim.fn.writefile
            local writes = 0
            vim.fn.writefile = function(written, written_path)
                writes = writes + 1
                if writes >= 2 then
                    error("disk full", 0)
                end
                return real_writefile(written, written_path)
            end

            local err = hg.stage_selection(bufnr, 3, 3, "")

            vim.fn.writefile = real_writefile

            assert.is_true(
                err:find("commit failed", 1, true) ~= nil,
                "error should name the failed commit: " .. tostring(err)
            )
            assert.is_true(
                err:find("restore failed", 1, true) ~= nil,
                "error should name the failed restore: " .. tostring(err)
            )
        end
    )

    it("should drop an inserted line when reset", function()
        local lines = { "keep", "a", "inserted", "b", "keep2", "c", "keep3" }
        vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)

        local err = hg.reset_selection(bufnr, 3, 3)

        assert.is_nil(err, "reset should not fail")
        assert.are.same(
            { "keep", "a", "b", "keep2", "c", "keep3" },
            vim.api.nvim_buf_get_lines(bufnr, 0, -1, false),
            "buffer drops the inserted line"
        )
    end)

    it("should restore a deleted line when reset", function()
        local lines = { "keep", "a", "keep2", "c", "keep3" }
        vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)

        local err = hg.reset_selection(bufnr, 2, 2)

        assert.is_nil(err, "reset should not fail")
        assert.are.same(
            { "keep", "a", "b", "keep2", "c", "keep3" },
            vim.api.nvim_buf_get_lines(bufnr, 0, -1, false),
            "buffer restores the deleted line"
        )
    end)

    it("should report an empty selection when staged in hg", function()
        local err = hg.stage_selection(bufnr, 1, 1, "staged")

        assert.are.equal(
            "no change in the selected range",
            err,
            "a range away from changes reports no change"
        )
    end)
end)

describe("vcssigns hg backend with CRLF", function()
    local dir, bufnr

    before_each(function()
        dir, bufnr = scratch { "keep\r", "a\r", "b\r", "keep2\r", "c\r" }
        vim.bo[bufnr].fileformat = "dos"
    end)

    after_each(function()
        restore_hg_env()
        vim.cmd "enew"
        vim.api.nvim_buf_delete(bufnr, { force = true })
        vim.fn.delete(dir, "rf")
    end)

    it("should keep one CR per line after staging when staged in hg", function()
        local lines = { "keep", "A", "b", "keep2", "c" }
        vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)

        local err = hg.stage_selection(bufnr, 2, 2, "staged")

        assert.is_nil(err, "stage should not fail")
        assert.are.equal(
            "keep\r\nA\r\nb\r\nkeep2\r\nc\r\n",
            read_raw(dir .. "/f.txt"),
            "disk keeps exactly one CR per line"
        )
        assert.are.same(
            lines,
            vim.api.nvim_buf_get_lines(bufnr, 0, -1, false),
            "buffer keeps every full line"
        )
    end)

    it("should keep one CR per line after reset when staged in hg", function()
        vim.api.nvim_buf_set_lines(
            bufnr,
            0,
            -1,
            false,
            { "keep", "A", "b", "keep2", "c" }
        )

        local err = hg.reset_selection(bufnr, 2, 2)

        assert.is_nil(err, "reset should not fail")
        assert.are.equal(
            "keep\r\na\r\nb\r\nkeep2\r\nc\r\n",
            read_raw(dir .. "/f.txt"),
            "disk keeps exactly one CR per line"
        )
    end)
end)
