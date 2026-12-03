local jj = require "default.plugin.vcssigns.jj"

local function system(args)
    local result = vim.system(args, { text = true }):wait()
    assert.are.equal(0, result.code, result.stderr)
end

local function init_jj(dir)
    local result = vim.system({ "jj", "git", "init", dir }, { text = true })
        :wait()
    if result.code ~= 0 then
        -- jj 0.7.x has init at the top level.
        result = vim.system({ "jj", "init", "--git", dir }, { text = true })
            :wait()
        assert.are.equal(0, result.code, result.stderr)
    end
end

local function command(args)
    local result = vim.system(args, { text = true }):wait()
    return result.stdout or ""
end

local function scratch(lines)
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    vim.env.JJ_USER = "t"
    vim.env.JJ_EMAIL = "t@t"
    vim.env.JJ_EDITOR = "true"
    init_jj(dir)
    vim.fn.writefile(lines, dir .. "/f.txt")
    system { "jj", "-R", dir, "commit", "-m", "init" }
    vim.cmd("noautocmd edit! " .. dir .. "/f.txt")
    return dir, vim.api.nvim_get_current_buf()
end

local function diff(dir, revision)
    return command {
        "jj",
        "-R",
        dir,
        "diff",
        "--color=never",
        "--git",
        "-r",
        revision,
    }
end

local function read_raw(path)
    local handle = assert(io.open(path, "rb"))
    local content = handle:read "*a"
    handle:close()
    return content
end

-- Plenary runs the specs in one process, so the jj variables are captured
-- before the first scratch and restored after each test.
local jj_env_keys = { "JJ_USER", "JJ_EMAIL", "JJ_EDITOR" }
local saved_jj_env = {}
for _, key in ipairs(jj_env_keys) do
    saved_jj_env[key] = vim.env[key]
end

local function restore_jj_env()
    for _, key in ipairs(jj_env_keys) do
        vim.env[key] = saved_jj_env[key]
    end
end

describe("vcssigns jj backend", function()
    local dir, bufnr

    before_each(function()
        dir, bufnr = scratch { "keep", "a", "b", "keep2", "c", "keep3" }
    end)

    after_each(function()
        restore_jj_env()
        vim.cmd "noautocmd enew"
        vim.api.nvim_buf_delete(bufnr, { force = true })
        vim.fn.delete(dir, "rf")
    end)

    it(
        "should put only the selected lines in the working copy when staged in jj",
        function()
            local lines = { "keep", "A", "B", "keep2", "C", "keep3" }
            vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)

            local err = jj.stage_selection(bufnr, 3, 3, "staged")

            assert.is_nil(err, "stage should not fail")
            local current = diff(dir, "@")
            assert.is_true(
                current:find("+B", 1, true) ~= nil,
                "the selected line B moves to the working copy"
            )
            assert.is_nil(
                current:find("+A", 1, true),
                "the unselected line A leaves the working copy"
            )
            assert.are.same(
                lines,
                vim.fn.readfile(dir .. "/f.txt"),
                "disk keeps every line"
            )
        end
    )

    it(
        "should leave the unselected lines in the parent when staged in jj",
        function()
            local lines = { "keep", "A", "B", "keep2", "C", "keep3" }
            vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)

            local err = jj.stage_selection(bufnr, 3, 3, "staged")

            assert.is_nil(err, "stage should not fail")
            local parent = diff(dir, "@-")
            assert.is_true(
                parent:find("+A", 1, true) ~= nil,
                "the unselected line A stays in the parent"
            )
            assert.is_nil(
                parent:find("+B", 1, true),
                "the selected line B leaves the parent"
            )
        end
    )

    it(
        "should refuse staging when another file changed to avoid sweeping it into the parent",
        function()
            vim.fn.writefile({ "x", "Y" }, dir .. "/g.txt")
            local lines = { "keep", "A", "B", "keep2", "C", "keep3" }
            vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)

            local err = jj.stage_selection(bufnr, 3, 3, "staged")

            assert.is_true(
                err ~= nil and err ~= "",
                "another changed file refuses staging"
            )
            assert.is_true(
                err:find("g.txt", 1, true) ~= nil,
                "the error names the other file"
            )
            local log = command { "jj", "-R", dir, "log", "--no-graph" }
            assert.is_nil(log:find("staged", 1, true), "no commit was created")
        end
    )

    it("should report a failed restore write when staged in jj", function()
        local lines = { "keep", "A", "B", "keep2", "C", "keep3" }
        vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
        vim.fn.setfperm(dir .. "/f.txt", "r--r--r--")

        local err = jj.stage_selection(bufnr, 3, 3, "staged")

        vim.fn.setfperm(dir .. "/f.txt", "rw-r--r--")
        assert.is_true(
            err:find("restore failed", 1, true) ~= nil,
            "error should name the failed restore: " .. tostring(err)
        )
    end)

    it(
        "should report a failed restore after a committed stage when staged in jj",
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

            local err = jj.stage_selection(bufnr, 3, 3, "staged")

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
                { "keep", "A", "b", "keep2", "C", "keep3" },
                vim.fn.readfile(dir .. "/f.txt"),
                "disk keeps the committed rest"
            )
            assert.are.same(
                lines,
                vim.api.nvim_buf_get_lines(bufnr, 0, -1, false),
                "buffer keeps every line"
            )
        end
    )

    it(
        "should report a failed commit together with a failed restore when staged in jj",
        function()
            local lines = { "keep", "A", "B", "keep2", "C", "keep3" }
            vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)

            local real_system = vim.system
            local real_writefile = vim.fn.writefile
            local writes = 0
            vim.system = function(cmd)
                if vim.tbl_contains(cmd, "commit") then
                    return {
                        wait = function()
                            return { code = 1, stderr = "boom" }
                        end,
                    }
                end
                return real_system(cmd, { text = true })
            end
            vim.fn.writefile = function(written, written_path)
                writes = writes + 1
                if writes >= 2 then
                    error("disk full", 0)
                end
                return real_writefile(written, written_path)
            end

            local err = jj.stage_selection(bufnr, 3, 3, "staged")

            vim.system = real_system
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

        local err = jj.reset_selection(bufnr, 3, 3)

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

        local err = jj.reset_selection(bufnr, 2, 2)

        assert.is_nil(err, "reset should not fail")
        assert.are.same(
            { "keep", "a", "b", "keep2", "c", "keep3" },
            vim.api.nvim_buf_get_lines(bufnr, 0, -1, false),
            "buffer restores the deleted line"
        )
    end)

    it("should report an empty selection when staged in jj", function()
        local err = jj.stage_selection(bufnr, 1, 1, "staged")

        assert.are.equal(
            "no change in the selected range",
            err,
            "a range away from changes reports no change"
        )
    end)
end)

describe("vcssigns jj backend with CRLF", function()
    local dir, bufnr

    before_each(function()
        dir, bufnr = scratch { "keep\r", "a\r", "b\r", "keep2\r", "c\r" }
        vim.bo[bufnr].fileformat = "dos"
    end)

    after_each(function()
        restore_jj_env()
        vim.cmd "enew"
        vim.api.nvim_buf_delete(bufnr, { force = true })
        vim.fn.delete(dir, "rf")
    end)

    it("should keep one CR per line after staging when staged in jj", function()
        local lines = { "keep", "A", "b", "keep2", "c" }
        vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)

        local err = jj.stage_selection(bufnr, 2, 2, "staged")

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

    it("should keep one CR per line after reset when staged in jj", function()
        vim.api.nvim_buf_set_lines(
            bufnr,
            0,
            -1,
            false,
            { "keep", "A", "b", "keep2", "c" }
        )

        local err = jj.reset_selection(bufnr, 2, 2)

        assert.is_nil(err, "reset should not fail")
        assert.are.equal(
            "keep\r\na\r\nb\r\nkeep2\r\nc\r\n",
            read_raw(dir .. "/f.txt"),
            "disk keeps exactly one CR per line"
        )
    end)
end)
