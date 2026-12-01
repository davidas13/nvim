local diff = require "default.plugin.diff"
local sources = require "default.plugin.diff.sources"

describe("diff log commit summary", function()
    local repo
    local original_cwd
    local original_commit_files
    local commit_files_calls

    local function run(args)
        local result = vim.system(args, { cwd = repo, text = true }):wait()
        assert.are.equal(0, result.code, vim.inspect(result.stderr))
    end

    local function write(path, text)
        local handle = assert(io.open(path, "w"))
        handle:write(text)
        handle:close()
    end

    local function focus_row(panel, row)
        vim.api.nvim_win_set_cursor(panel.win, { row, 0 })
        vim.api.nvim_exec_autocmds("CursorMoved", { buffer = panel.buf })
    end

    local function settle()
        vim.wait(200)
    end

    local function buffer_text(buf)
        return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
    end

    before_each(function()
        original_cwd = vim.fn.getcwd()
        repo = vim.fn.tempname()
        vim.fn.mkdir(repo, "p")
        write(repo .. "/file.txt", "one\n")
        run {
            "git",
            "-C",
            repo,
            "init",
            "-q",
            "-b",
            "main",
        }
        run { "git", "-C", repo, "config", "user.email", "test@example.com" }
        run { "git", "-C", repo, "config", "user.name", "Test" }
        run { "git", "-C", repo, "add", "." }
        run { "git", "-C", repo, "commit", "-qm", "first commit" }
        write(repo .. "/file.txt", "two\n")
        write(repo .. "/other.txt", "second file\n")
        run { "git", "-C", repo, "add", "." }
        run { "git", "-C", repo, "commit", "-qm", "second commit" }
        vim.cmd.cd(repo)
        original_commit_files = sources.commit_files
        commit_files_calls = 0
        sources.commit_files = function(...)
            commit_files_calls = commit_files_calls + 1
            return original_commit_files(...)
        end
    end)

    after_each(function()
        sources.commit_files = original_commit_files
        pcall(diff.close)
        vim.cmd.cd(original_cwd)
        vim.wait(500)
        vim.fn.delete(repo, "rf")
    end)

    it("should defer preview work until the cursor settles", function()
        local panels = diff.repo_log()
        local baseline = commit_files_calls
        for _, row in ipairs { 1, 2, 3, 1 } do
            focus_row(panels[1], row)
        end
        assert.are.equal(
            baseline,
            commit_files_calls,
            "expected no preview work while the cursor is moving"
        )
        settle()
        assert.is_true(
            commit_files_calls > baseline,
            "expected preview work after the cursor settles"
        )
    end)

    it("should show commit summary when message row is focused", function()
        local panels = diff.repo_log()
        focus_row(panels[1], 2)
        settle()
        local pane = panels[1].session.pane
        local left = buffer_text(pane.base_buf)
        local right = buffer_text(pane.work_buf)
        assert.are.equal(0, #panels[2].entries, "file list is empty")
        assert.is_true(left:find("commit  ", 1, true) ~= nil, "commit hash")
        assert.is_true(left:find("author  Test", 1, true) ~= nil, "author")
        assert.is_true(left:find("files   2", 1, true) ~= nil, "file count")
        assert.is_true(
            right:find("second commit", 1, true) ~= nil,
            "commit body"
        )
        assert.is_false(
            vim.api.nvim_win_get_option(pane.base_win, "diff"),
            "diff disabled in summary mode"
        )
    end)

    it("should restore file diff when metadata row is focused", function()
        local panels = diff.repo_log()
        focus_row(panels[1], 2)
        focus_row(panels[1], 1)
        settle()
        assert.is_true(#panels[2].entries > 0, "file list restored")
        local pane = panels[1].session.pane
        assert.is_true(
            vim.api.nvim_win_get_option(pane.base_win, "diff"),
            "diff enabled in file mode"
        )
    end)

    it("should restore the focused file row after summary mode", function()
        local panels = diff.repo_log()
        focus_row(panels[2], 2)
        local expected_file = panels[2].entries[2].file
        focus_row(panels[1], 2)
        focus_row(panels[1], 1)
        settle()
        assert.are.equal(
            2,
            vim.api.nvim_win_get_cursor(panels[2].win)[1],
            "expected file row 2 after returning from summary mode"
        )
        assert.are.equal(
            expected_file,
            panels[2].entries[2].file,
            "expected the same focused file after returning from summary mode"
        )
    end)
end)
