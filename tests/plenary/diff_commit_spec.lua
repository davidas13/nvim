local commit = require "default.plugin.diff.commit"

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
    local r = vim.system(args, { text = true }):wait()
    assert.are.equal(0, r.code, r.stderr)
    return r.stdout or ""
end

local function stub_input(message)
    vim.ui.input = function(opts, cb)
        cb(message)
    end
end

local function stub_notify(messages)
    vim.notify = function(msg)
        messages[#messages + 1] = msg
    end
end

local function make_lines()
    local lines = {}
    for i = 1, 12 do
        lines[i] = "line " .. i
    end
    return lines
end

local function init_jj(dir)
    local r = vim.system({ "jj", "git", "init", dir }, { text = true }):wait()
    if r.code ~= 0 then
        -- jj 0.7.x has init at the top level.
        r = vim.system({ "jj", "init", "--git", dir }, { text = true }):wait()
        assert.are.equal(0, r.code, r.stderr)
    end
end

local function scratch(kind)
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    local lines = make_lines()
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

describe("diff commit view", function()
    local dir, bufnr, message, notes, input_opts

    before_each(function()
        message = nil
        notes = {}
        stub_notify(notes)
        stub_input "commit message from test"
        if #vim.api.nvim_list_tabpages() > 1 then
            vim.cmd "tabclose"
        end
    end)

    after_each(function()
        restore_env()
        if #vim.api.nvim_list_tabpages() > 1 then
            vim.cmd "tabclose"
        end
        vim.fn.delete(dir, "rf")
        dir = nil
    end)

    it("should lay out three windows when opened on a git file", function()
        dir, bufnr = scratch "git"
        local tabs_before = #vim.api.nvim_list_tabpages()

        commit.open(dir .. "/f.txt")

        assert.are.equal(
            tabs_before + 1,
            #vim.api.nvim_list_tabpages(),
            "the view opens in its own tab"
        )
        assert.are.equal(
            3,
            #vim.api.nvim_tabpage_list_wins(0),
            "editor, diff, and panel windows exist"
        )
        assert.are.equal(
            "diff",
            vim.bo[vim.api.nvim_win_get_buf(vim.fn.win_getid(vim.fn.winnr "j"))].filetype,
            "the bottom window holds the diff"
        )
    end)

    it("should stage through add and commit through write in git", function()
        dir, bufnr = scratch "git"
        commit.open(dir .. "/f.txt")
        local view = commit.view()

        vim.api.nvim_buf_set_lines(bufnr, 4, 5, false, { "line 5 edited" })
        vim.cmd "silent! write"

        assert.is_true(
            #notes > 0 and notes[1]:find("Nothing staged", 1, true) ~= nil,
            "saving without staging tells the user to add"
        )

        commit.add()
        assert.are.equal(
            1,
            #view.panel.entries,
            "the commit panel lists the staged file"
        )

        vim.cmd "silent! write"

        assert.are.equal(
            "commit message from test",
            vim.trim(system { "git", "-C", dir, "log", "-1", "--format=%s" }),
            "the write creates the commit"
        )
    end)

    it("should restore the git file to its committed state", function()
        dir, bufnr = scratch "git"
        commit.open(dir .. "/f.txt")

        vim.api.nvim_buf_set_lines(bufnr, 4, 5, false, { "line 5 edited" })
        commit.restore()

        assert.are.same(
            make_lines(),
            vim.api.nvim_buf_get_lines(bufnr, 0, -1, false),
            "the buffer returns to the committed lines"
        )
    end)

    it("should commit the edited hg file on write", function()
        dir, bufnr = scratch "hg"
        commit.open(dir .. "/f.txt")

        vim.api.nvim_buf_set_lines(bufnr, 4, 5, false, { "line 5 edited" })
        vim.cmd "silent! write"

        assert.are.equal(
            "commit message from test",
            vim.trim(
                system { "hg", "-R", dir, "log", "-r", "tip", "-T", "{desc}" }
            ),
            "the write commits the file"
        )
    end)

    it("should commit the jj working copy through add", function()
        dir, bufnr = scratch "jj"
        commit.open(dir .. "/f.txt")

        vim.api.nvim_buf_set_lines(bufnr, 4, 5, false, { "line 5 edited" })
        commit.add()

        local desc = vim.trim(system {
            "jj",
            "-R",
            dir,
            "log",
            "-r",
            "@-",
            "--no-graph",
            "-T",
            "description.first_line()",
        })
        assert.are.equal(
            "commit message from test",
            desc,
            "add commits the change"
        )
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
        assert.are.equal("", current, "the working copy is clean after add")
    end)

    it("should stage and reset a hunk range in git", function()
        dir, bufnr = scratch "git"
        commit.open(dir .. "/f.txt")

        vim.api.nvim_buf_set_lines(bufnr, 4, 5, false, { "line 5 edited" })
        vim.api.nvim_buf_set_lines(bufnr, 6, 7, false, { "line 7 edited" })
        commit.stage_hunk(5, 5)

        local cached =
            system { "git", "-C", dir, "diff", "--cached", "--", "f.txt" }
        assert.is_true(cached:find("line 5 edited", 1, true) ~= nil)
        assert.is_nil(
            cached:find("line 7 edited", 1, true),
            "only the staged hunk enters the index"
        )

        commit.reset_hunk(7, 7)

        local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
        assert.are.equal(
            "line 7",
            lines[7],
            "the reset line returns to the index state"
        )
        assert.are.equal(
            "line 5 edited",
            lines[5],
            "the staged hunk stays in the buffer"
        )
    end)

    it("should close the commit view when DiffClose runs", function()
        dir, bufnr = scratch "git"
        local tabs_before = #vim.api.nvim_list_tabpages()
        commit.open(dir .. "/f.txt")

        vim.cmd "DiffClose"

        assert.is_nil(commit.view(), "the commit session ends")
        assert.are.equal(
            tabs_before,
            #vim.api.nvim_list_tabpages(),
            "the commit tab closes"
        )
    end)
end)
