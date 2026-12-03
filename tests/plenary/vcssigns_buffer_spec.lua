local vcssigns = require "default.plugin.vcssigns"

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
    return result.stdout or ""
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

local function scratch(kind, lines)
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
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

local function change(bufnr)
    vim.api.nvim_buf_set_lines(
        bufnr,
        0,
        -1,
        false,
        { "keep", "A", "b", "keep2", "c" }
    )
end

describe("vcssigns buffer actions", function()
    local dir, bufnr, backend

    before_each(function()
        dir, bufnr = scratch("git", { "keep", "a", "b", "keep2", "c" })
        backend = vcssigns.state(bufnr)
    end)

    after_each(function()
        restore_env()
        vim.cmd "enew"
        vim.api.nvim_buf_delete(bufnr, { force = true })
        vim.fn.delete(dir, "rf")
    end)

    it(
        "should stage the whole git file into the index when the whole file changes",
        function()
            change(bufnr)

            local err = backend.stage_buffer(bufnr)

            assert.is_nil(err, "stage should not fail")
            local cached =
                system { "git", "-C", dir, "diff", "--cached", "--", "f.txt" }
            assert.is_true(cached:find("+A", 1, true) ~= nil)
            local worktree = system { "git", "-C", dir, "diff", "--", "f.txt" }
            assert.are.equal("", worktree, "no unstaged change remains")
        end
    )

    it(
        "should reset the whole git file to the index when the whole file changes",
        function()
            change(bufnr)

            local err = backend.reset_buffer(bufnr)

            assert.is_nil(err, "reset should not fail")
            assert.are.same(
                { "keep", "a", "b", "keep2", "c" },
                vim.api.nvim_buf_get_lines(bufnr, 0, -1, false),
                "buffer returns to the index content"
            )
            assert.are.equal(
                "",
                system { "git", "-C", dir, "diff", "--", "f.txt" },
                "the working file is clean"
            )
        end
    )

    it(
        "should stage the whole hg file into a commit when the whole file changes",
        function()
            vim.fn.delete(dir, "rf")
            dir, bufnr = scratch("hg", { "keep", "a", "b", "keep2", "c" })
            backend = vcssigns.state(bufnr)
            change(bufnr)

            local err = backend.stage_buffer(bufnr, "whole")

            assert.is_nil(err, "stage should not fail")
            local desc =
                system { "hg", "-R", dir, "log", "-r", "tip", "-T", "{desc}" }
            assert.are.equal("whole", vim.trim(desc), "tip description")
            local diff = system { "hg", "-R", dir, "diff" }
            assert.are.equal("", diff, "no working change remains")
        end
    )

    it(
        "should reset the whole hg file to its parent when the whole file changes",
        function()
            vim.fn.delete(dir, "rf")
            dir, bufnr = scratch("hg", { "keep", "a", "b", "keep2", "c" })
            backend = vcssigns.state(bufnr)
            change(bufnr)

            local err = backend.reset_buffer(bufnr)

            assert.is_nil(err, "reset should not fail")
            assert.are.same(
                { "keep", "a", "b", "keep2", "c" },
                vim.api.nvim_buf_get_lines(bufnr, 0, -1, false),
                "buffer returns to parent content"
            )
        end
    )

    it(
        "should stage the whole jj file into a commit when the whole file changes",
        function()
            vim.fn.delete(dir, "rf")
            dir, bufnr = scratch("jj", { "keep", "a", "b", "keep2", "c" })
            backend = vcssigns.state(bufnr)
            change(bufnr)

            local err = backend.stage_buffer(bufnr, "whole")

            assert.is_nil(err, "stage should not fail")
            local current = system {
                "jj",
                "-R",
                dir,
                "diff",
                "--color=never",
                "--git",
                "-r",
                "@",
            }
            assert.are.equal("", current, "the working copy is clean")
            local parent = system {
                "jj",
                "-R",
                dir,
                "diff",
                "--color=never",
                "--git",
                "-r",
                "@-",
            }
            assert.is_true(parent:find("+A", 1, true) ~= nil)
        end
    )

    it(
        "should reset the whole jj file to its parent when the whole file changes",
        function()
            vim.fn.delete(dir, "rf")
            dir, bufnr = scratch("jj", { "keep", "a", "b", "keep2", "c" })
            backend = vcssigns.state(bufnr)
            change(bufnr)

            local err = backend.reset_buffer(bufnr)

            assert.is_nil(err, "reset should not fail")
            assert.are.same(
                { "keep", "a", "b", "keep2", "c" },
                vim.api.nvim_buf_get_lines(bufnr, 0, -1, false),
                "buffer returns to parent content"
            )
        end
    )
end)
