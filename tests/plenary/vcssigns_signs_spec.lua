local vcssigns = require "default.plugin.vcssigns"
local signs = require "default.plugin.vcssigns.signs"

local ns = vim.api.nvim_create_namespace "vcssigns"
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

local function extmarks(bufnr)
    return vim.api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, { details = true })
end

describe("vcssigns signs", function()
    local dir, bufnr

    after_each(function()
        if dir then
            restore_env()
            vim.cmd "enew"
            vim.api.nvim_buf_delete(bufnr, { force = true })
            vim.fn.delete(dir, "rf")
            dir = nil
        end
    end)

    for _, kind in ipairs { "git", "hg", "jj" } do
        it(
            "should mark a changed line when the buffer is attached in " .. kind,
            function()
                dir, bufnr = scratch(kind, { "keep", "a", "b", "keep2", "c" })
                vim.api.nvim_buf_set_lines(
                    bufnr,
                    0,
                    -1,
                    false,
                    { "keep", "A", "b", "keep2", "c" }
                )

                local backend = vcssigns.state(bufnr)
                signs.refresh(bufnr, backend)

                local found = extmarks(bufnr)
                assert.are.equal(
                    1,
                    #found,
                    "one change produces one sign in " .. kind
                )
                assert.are.equal(
                    1,
                    found[1][2],
                    "the sign sits on the changed row"
                )
                assert.are.equal(
                    "┃",
                    vim.trim(found[1][4].sign_text),
                    "the change sign text"
                )
                assert.are.equal(
                    "VcsSignsChange",
                    found[1][4].sign_hl_group,
                    "the change sign highlight"
                )
            end
        )
    end

    it("should clear signs when the buffer matches the base", function()
        dir, bufnr = scratch("git", { "keep", "a", "b", "keep2", "c" })
        vim.api.nvim_buf_set_lines(
            bufnr,
            0,
            -1,
            false,
            { "keep", "A", "b", "keep2", "c" }
        )
        local backend = vcssigns.state(bufnr)
        signs.refresh(bufnr, backend)
        assert.are.equal(1, #extmarks(bufnr), "a change has a sign")

        vim.api.nvim_buf_set_lines(
            bufnr,
            0,
            -1,
            false,
            { "keep", "a", "b", "keep2", "c" }
        )
        signs.refresh(bufnr, backend)

        assert.are.equal(0, #extmarks(bufnr), "a clean buffer has no signs")
    end)

    it(
        "should clear signs through the toggle helper when a buffer is attached",
        function()
            dir, bufnr = scratch("git", { "keep", "a", "b" })
            vim.api.nvim_buf_set_lines(
                bufnr,
                0,
                -1,
                false,
                { "keep", "A", "b" }
            )
            local backend = vcssigns.state(bufnr)
            signs.refresh(bufnr, backend)
            assert.are.equal(1, #extmarks(bufnr), "a change has a sign")

            signs.clear(bufnr)
            assert.are.equal(0, #extmarks(bufnr), "clearing removes the sign")

            signs.refresh(bufnr, backend)
            assert.are.equal(1, #extmarks(bufnr), "refresh restores the sign")
        end
    )

    it("should mark a deleted line when a buffer is attached", function()
        dir, bufnr = scratch("git", { "keep", "a", "b", "keep2", "c" })
        vim.api.nvim_buf_set_lines(
            bufnr,
            0,
            -1,
            false,
            { "keep", "b", "keep2", "c" }
        )

        signs.refresh(bufnr, vcssigns.state(bufnr))

        local found = extmarks(bufnr)
        assert.are.equal(1, #found, "one deletion produces one sign")
        assert.are.equal(
            "VcsSignsTopdelete",
            found[1][4].sign_hl_group,
            "the zero count side anchors the deletion at line one"
        )
    end)
end)
