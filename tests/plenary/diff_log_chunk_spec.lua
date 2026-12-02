local diff = require "default.plugin.diff"
local sources = require "default.plugin.diff.sources"

describe("diff log chunk paging", function()
    local repo
    local original_cwd
    local panels
    local full

    local function run(args)
        local result = vim.system(args, { cwd = repo, text = true }):wait()
        assert.are.equal(0, result.code, vim.inspect(result.stderr))
    end

    local function write(path, text)
        local handle = assert(io.open(path, "w"))
        handle:write(text)
        handle:close()
    end

    local function buffer_lines(panel)
        return vim.api.nvim_buf_get_lines(panel.buf, 0, -1, false)
    end

    local function assert_labels(panel, first_row, label)
        local lines = buffer_lines(panel)
        for index, line in ipairs(lines) do
            assert.are.equal(
                full[first_row + index - 1].label,
                line,
                label .. ": row " .. first_row + index - 1
            )
        end
    end

    local function assert_commit_indexes(panel, first_row, label)
        for index, commit_index in ipairs(panel.line_commits) do
            assert.are.equal(
                full[first_row + index - 1].commit_index,
                commit_index,
                label .. ": commit index at row " .. first_row + index - 1
            )
        end
    end

    before_each(function()
        original_cwd = vim.fn.getcwd()
        repo = vim.fn.tempname()
        vim.fn.mkdir(repo, "p")
        write(repo .. "/file.txt", "one\n")
        run { "git", "-C", repo, "init", "-q", "-b", "main" }
        run { "git", "-C", repo, "config", "user.email", "test@example.com" }
        run { "git", "-C", repo, "config", "user.name", "Test" }
        for index = 1, 12 do
            write(repo .. "/file.txt", "revision " .. index .. "\n")
            run { "git", "-C", repo, "add", "." }
            run {
                "git",
                "-C",
                repo,
                "commit",
                "-qm",
                "commit " .. index,
            }
        end
        vim.cmd.cd(repo)
        diff.setup {
            listing_style = "list",
            tree_style = "unicode",
            log_paging = "chunk",
            log_max_count = 4,
            log_order = "date",
        }
        panels = diff.repo_log()
        full = sources.repo_log_graph "git"
        vim.api.nvim_win_set_height(panels[1].win, 10)
    end)

    after_each(function()
        pcall(diff.close)
        diff.setup {
            log_paging = "page",
            log_max_count = 5000,
            log_order = "date",
            page_size = 100,
        }
        vim.cmd.cd(original_cwd)
        vim.wait(500)
        vim.fn.delete(repo, "rf")
    end)

    it("should load only the configured number of commits", function()
        local lines = buffer_lines(panels[1])
        assert.are.equal(8, #lines, "expected four commits as buffer rows")
        assert_labels(panels[1], 1, "initial chunk")
        assert_commit_indexes(panels[1], 1, "initial chunk")
    end)

    it("should load the next chunk when page advances", function()
        panels[1].set_page(2)
        assert_labels(panels[1], 9, "next chunk")
        assert_commit_indexes(panels[1], 9, "next chunk")
    end)

    it("should load the previous chunk when page moves back", function()
        panels[1].set_page(2)
        panels[1].set_page(0)
        assert_labels(panels[1], 1, "previous chunk")
        assert_commit_indexes(panels[1], 1, "previous chunk")
    end)

    it("should keep commit order across repeated chunk paging", function()
        panels[1].set_page(2)
        panels[1].set_page(3)
        panels[1].set_page(0)
        panels[1].set_page(2)
        assert_labels(panels[1], 17, "repeated chunk paging")
        assert_commit_indexes(panels[1], 17, "repeated chunk paging")
    end)

    it("should reload the first bounded chunk on refresh", function()
        panels[1].set_page(2)
        assert_labels(panels[1], 9, "before refresh")
        vim.api.nvim_set_current_win(panels[1].win)
        diff.refresh()
        assert.are.equal(
            8,
            #buffer_lines(panels[1]),
            "expected four commits as buffer rows after refresh"
        )
        assert_labels(panels[1], 1, "after refresh")
        assert_commit_indexes(panels[1], 1, "after refresh")
    end)
end)
