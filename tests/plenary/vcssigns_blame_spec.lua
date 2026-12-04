local vcssigns = require "default.plugin.vcssigns"
local blame = require "default.plugin.vcssigns.blame"

local env_keys = { "HGUSER", "HGEDITOR", "JJ_USER", "JJ_EMAIL", "JJ_EDITOR" }
local saved_env = {}
for _, key in ipairs(env_keys) do
    saved_env[key] = vim.env[key]
end

local function restore_env()
    for _, key in ipairs(env_keys) do
        vim.env[key] = saved_env[key]
    end
end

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

local function scratch(kind)
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    local lines = { "keep", "a", "b" }
    if kind == "git" then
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
    elseif kind == "hg" then
        vim.env.HGUSER = "t"
        vim.env.HGEDITOR = "true"
        system { "hg", "init", dir }
        vim.fn.writefile(lines, dir .. "/f.txt")
        system { "hg", "-R", dir, "add", dir .. "/f.txt" }
        system { "hg", "-R", dir, "commit", "-m", "init" }
    else
        vim.env.JJ_USER = "t"
        vim.env.JJ_EMAIL = "t@t"
        vim.env.JJ_EDITOR = "true"
        init_jj(dir)
        vim.fn.writefile(lines, dir .. "/f.txt")
        system { "jj", "-R", dir, "commit", "-m", "init" }
    end
    vim.cmd("edit! " .. dir .. "/f.txt")
    return dir, vim.api.nvim_get_current_buf()
end

describe("vcssigns blame", function()
    local dir, bufnr, win

    after_each(function()
        if win and vim.api.nvim_win_is_valid(win) then
            vim.api.nvim_win_close(win, true)
        end
        win = nil
        restore_env()
        vim.cmd "enew"
        if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
            vim.api.nvim_buf_delete(bufnr, { force = true })
        end
        bufnr = nil
        vim.fn.delete(dir, "rf")
    end)

    local function shown()
        return table.concat(
            vim.api.nvim_buf_get_lines(
                vim.api.nvim_win_get_buf(win),
                0,
                -1,
                false
            ),
            "\n"
        )
    end

    it(
        "should show the git author and summary when the current line is blamed",
        function()
            dir, bufnr = scratch "git"
            vim.api.nvim_win_set_cursor(0, { 2, 0 })

            win = blame.blame_line(bufnr, vcssigns.state(bufnr), "git")

            assert.is_true(
                shown():find("init", 1, true) ~= nil,
                "the commit summary appears in blame"
            )
        end
    )

    it(
        "should show the hg author and summary when the current line is blamed",
        function()
            dir, bufnr = scratch "hg"
            vim.api.nvim_win_set_cursor(0, { 2, 0 })

            win = blame.blame_line(bufnr, vcssigns.state(bufnr), "hg")

            assert.is_true(
                shown():find("init", 1, true) ~= nil,
                "the commit summary appears in blame"
            )
        end
    )

    it(
        "should toggle inline blame on the current line when the current line is blamed",
        function()
            dir, bufnr = scratch "git"
            vim.api.nvim_win_set_cursor(0, { 2, 0 })
            local backend = vcssigns.state(bufnr)
            local inline = vim.api.nvim_create_namespace "vcssigns_blame"

            blame.toggle(bufnr, backend, "git")

            local marks = vim.api.nvim_buf_get_extmarks(
                bufnr,
                inline,
                0,
                -1,
                { details = true }
            )
            assert.are.equal(1, #marks, "one inline mark appears")
            local text = marks[1][4].virt_text[1][1]
            assert.is_true(
                text:find("init", 1, true) ~= nil,
                "the inline mark names the commit"
            )

            blame.toggle(bufnr, backend, "git")
            assert.are.equal(
                0,
                #vim.api.nvim_buf_get_extmarks(bufnr, inline, 0, -1, {}),
                "toggling off clears the mark"
            )
        end
    )

    it(
        "should leave v:errmsg empty when the cursor moves with inline blame on",
        function()
            dir, bufnr = scratch "git"
            local backend = vcssigns.state(bufnr)
            vim.v.errmsg = ""

            blame.toggle(bufnr, backend, "git")
            vim.api.nvim_win_set_cursor(0, { 2, 0 })
            vim.api.nvim_exec_autocmds("CursorMoved", { buffer = bufnr })
            vim.api.nvim_win_set_cursor(0, { 3, 0 })
            vim.api.nvim_exec_autocmds("CursorMoved", { buffer = bufnr })
            vim.wait(150)

            assert.are.equal(
                "",
                vim.v.errmsg,
                "cursor moves report no autocmd error"
            )
            blame.toggle(bufnr, backend, "git")
        end
    )

    it(
        "should show the jj author and summary when the current line is blamed",
        function()
            dir, bufnr = scratch "jj"
            vim.api.nvim_win_set_cursor(0, { 2, 0 })

            local has_annotate = vim.system(
                { "jj", "file", "annotate", "--help" },
                { text = true }
            )
                :wait().code == 0
            win = blame.blame_line(bufnr, vcssigns.state(bufnr), "jj")

            if has_annotate then
                assert.is_true(
                    shown():find("init", 1, true) ~= nil,
                    "the change summary appears in blame"
                )
            else
                assert.is_true(
                    shown():find("not available", 1, true) ~= nil,
                    "older jj versions explain the missing command"
                )
            end
        end
    )

    it("should close the blame popup when the cursor moves", function()
        dir, bufnr = scratch "git"
        local backend = vcssigns.state(bufnr)
        vim.api.nvim_win_set_cursor(0, { 2, 0 })

        win = blame.blame_line(bufnr, backend, "git")

        vim.api.nvim_exec_autocmds("CursorMoved", { buffer = bufnr })

        assert.is_false(
            vim.api.nvim_win_is_valid(win),
            "the blame popup closes on cursor move"
        )
    end)

    it("should close the previous blame popup when a new one opens", function()
        dir, bufnr = scratch "git"
        local backend = vcssigns.state(bufnr)
        vim.api.nvim_win_set_cursor(0, { 2, 0 })

        local first = blame.blame_line(bufnr, backend, "git")
        win = blame.blame_line(bufnr, backend, "git")

        assert.is_false(
            vim.api.nvim_win_is_valid(first),
            "the first popup closes"
        )
        assert.is_true(
            vim.api.nvim_win_is_valid(win),
            "the second popup stays open"
        )
    end)
end)
