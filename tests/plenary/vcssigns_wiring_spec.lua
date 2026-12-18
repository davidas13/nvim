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

describe("vcssigns wiring", function()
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

    it(
        "should detect no repository in a plain buffer when a VCS buffer is opened",
        function()
            vim.cmd "enew"
            local _, name = vcssigns.state(vim.api.nvim_get_current_buf())
            assert.is_nil(name, "a plain buffer has no VCS")
        end
    )

    it("should not attach to a non-file buffer inside a repository", function()
        dir, bufnr = scratch("git", { "keep" })
        local scratch_buf = bufnr
        -- Directory listings (nvim.dir, netrw) are nowrite buffers
        -- whose names resolve inside a repository.
        bufnr = vim.api.nvim_create_buf(true, false)
        vim.api.nvim_buf_set_name(bufnr, dir .. "/g.txt")
        vim.bo[bufnr].buftype = "nowrite"
        vim.api.nvim_set_current_buf(bufnr)

        local _, name = vcssigns.state(bufnr)
        assert.is_nil(name, "a non-file buffer has no lines to sign")

        vcssigns.command { args = "refresh", range = 0 }
        local map = vim.fn.maparg("<leader>ghs", "n", false, true)
        assert.is_true(
            vim.tbl_isempty(map),
            "refresh installs no maps in a non-file buffer"
        )

        vim.api.nvim_buf_delete(bufnr, { force = true })
        bufnr = scratch_buf
        vim.api.nvim_set_current_buf(bufnr)
    end)

    for _, kind in ipairs { "git", "hg", "jj" } do
        it(
            "should attach the "
                .. kind
                .. " backend and its maps when a VCS buffer is opened",
            function()
                dir, bufnr = scratch(kind, { "keep", "a", "b" })
                local _, name = vcssigns.state(bufnr)
                assert.are.equal(kind, name, "attach picks " .. kind)
                local map = vim.fn.maparg("<leader>ghs", "n", false, true)
                assert.are.equal(
                    "Stage Hunk",
                    map.desc,
                    "the stage map carries a description"
                )
            end
        )
    end

    it(
        "should stage a command range in git when a VCS buffer is opened",
        function()
            dir, bufnr = scratch("git", { "keep", "a", "b", "keep2" })
            vim.api.nvim_buf_set_lines(
                bufnr,
                0,
                -1,
                false,
                { "keep", "A", "b", "keep2" }
            )

            vcssigns.command {
                args = "stage_hunk",
                range = 1,
                line1 = 2,
                line2 = 2,
            }

            local index =
                vim.split(system { "git", "-C", dir, "show", ":f.txt" }, "\n")
            if index[#index] == "" then
                table.remove(index)
            end
            assert.are.same(
                { "keep", "A", "b", "keep2" },
                index,
                "the index holds the staged line"
            )
        end
    )

    it(
        "should stage a command range and message in hg when a VCS buffer is opened",
        function()
            dir, bufnr = scratch("hg", { "keep", "a", "b", "keep2" })
            vim.api.nvim_buf_set_lines(
                bufnr,
                0,
                -1,
                false,
                { "keep", "A", "b", "keep2" }
            )

            vcssigns.command {
                args = "stage_hunk staged",
                range = 1,
                line1 = 2,
                line2 = 2,
            }

            local desc =
                system { "hg", "-R", dir, "log", "-r", "tip", "-T", "{desc}" }
            assert.are.equal("staged", vim.trim(desc), "tip description")
        end
    )

    it(
        "should stage a command range and message in jj when a VCS buffer is opened",
        function()
            dir, bufnr = scratch("jj", { "keep", "a", "b", "keep2" })
            vim.api.nvim_buf_set_lines(
                bufnr,
                0,
                -1,
                false,
                { "keep", "A", "b", "keep2" }
            )

            vcssigns.command {
                args = "stage_hunk staged",
                range = 1,
                line1 = 2,
                line2 = 2,
            }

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
            assert.is_true(
                current:find("+A", 1, true) ~= nil,
                "the selected line moves to the working copy"
            )
        end
    )
end)
