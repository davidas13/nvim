local diff = require "default.plugin.diff"
local sources = require "default.plugin.diff.sources"

describe("diff log stream paging", function()
    local repo
    local original_cwd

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

    local function buffer_lines(buf)
        return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    end

    before_each(function()
        original_cwd = vim.fn.getcwd()
        repo = vim.fn.tempname()
        vim.fn.mkdir(repo, "p")
        write(repo .. "/file.txt", "one\n")
        run { "git", "-C", repo, "init", "-q", "-b", "main" }
        run { "git", "-C", repo, "config", "user.email", "test@example.com" }
        run { "git", "-C", repo, "config", "user.name", "Test" }
        for index = 1, 4 do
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
    end)

    after_each(function()
        pcall(diff.close)
        diff.setup {
            log_paging = "page",
            log_chunk = 200,
            page_size = 100,
        }
        vim.cmd.cd(original_cwd)
        vim.fn.delete(repo, "rf")
    end)

    it("should render the same rows in a chunk as in the full graph", function()
        local full = sources.repo_log_graph "git"
        local chunk = sources.repo_log_graph_chunk("git", "unicode", nil, 1, 2)
        for index = 1, 4 do
            assert.are.equal(
                full[index].label,
                chunk[index].label,
                "expected chunk row " .. index .. " to match the full graph"
            )
        end
    end)

    it(
        "should load the next chunk when the more sentinel is focused",
        function()
            diff.setup {
                listing_style = "list",
                tree_style = "unicode",
                log_paging = "stream",
                log_chunk = 2,
            }
            local panels = diff.repo_log()
            local lines = buffer_lines(panels[1].buf)
            assert.are.equal(
                5,
                #lines,
                "expected two commits and a more sentinel"
            )
            assert.are.equal(
                "-- More --",
                lines[5],
                "expected the more sentinel"
            )

            focus_row(panels[1], 5)
            lines = buffer_lines(panels[1].buf)
            assert.are.equal(
                6,
                #lines,
                "expected the window to stay capped after loading more"
            )
            assert.are.equal(
                4,
                vim.api.nvim_win_get_cursor(panels[1].win)[1],
                "expected the cursor to follow its item after trimming"
            )
        end
    )

    it("should keep page mode when stream mode is not selected", function()
        diff.setup {
            listing_style = "list",
            tree_style = "unicode",
            log_paging = "page",
            page_size = 3,
        }
        local panels = diff.repo_log()
        local winbar = vim.api.nvim_win_get_option(panels[1].win, "winbar")
        assert.is_true(
            winbar:find("Page 1/", 1, true) ~= nil,
            "expected the page winbar in page mode"
        )
    end)
end)
