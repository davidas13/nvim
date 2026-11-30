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
        local children = sources.repo_log_child_index "git"
        local chunk =
            sources.repo_log_graph_chunk("git", "unicode", nil, 1, 2, children)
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
                7,
                #lines,
                "expected all four commits to be visible without trimming"
            )
            assert.are.equal(
                5,
                vim.api.nvim_win_get_cursor(panels[1].win)[1],
                "expected the cursor to stay on its row without trimming"
            )
        end
    )

    it("should load the next chunk from set_page in stream mode", function()
        diff.setup {
            listing_style = "list",
            tree_style = "unicode",
            log_paging = "stream",
            log_chunk = 2,
        }
        local panels = diff.repo_log()
        local before = #buffer_lines(panels[1].buf)
        panels[1].set_page(2)
        local after = #buffer_lines(panels[1].buf)
        assert.is_true(after > before, "expected set_page to append a chunk")
    end)

    it("should keep loaded rows aligned with the full graph", function()
        diff.setup {
            listing_style = "list",
            tree_style = "unicode",
            log_paging = "stream",
            log_chunk = 2,
        }
        local panels = diff.repo_log()
        local full = sources.repo_log_graph "git"
        local seen = {}
        for _ = 1, 4 do
            local lines = buffer_lines(panels[1].buf)
            local offset = panels[1].offset
            for index, line in ipairs(lines) do
                if line ~= "-- More --" then
                    seen[offset + index - 1] = line
                end
            end
            if lines[#lines] ~= "-- More --" then
                break
            end
            focus_row(panels[1], #lines)
        end
        for index, expected in ipairs(full) do
            assert.are.equal(
                expected.label,
                seen[index],
                "expected global row " .. index .. " to match the full graph"
            )
        end
    end)

    it("should stop loading after the history is exhausted", function()
        diff.setup {
            listing_style = "list",
            tree_style = "unicode",
            log_paging = "stream",
            log_chunk = 2,
        }
        local panels = diff.repo_log()
        for _ = 1, 6 do
            panels[1].set_page(2)
        end
        local lines = buffer_lines(panels[1].buf)
        assert.is_true(
            #lines > 0,
            "expected the panel to stay populated after repeated next page"
        )
        assert.is_true(
            lines[#lines] ~= "-- More --",
            "expected the sentinel to disappear at the end of history"
        )
    end)

    it("should trim loaded rows to the viewport height", function()
        for index = 5, 10 do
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
        diff.setup {
            listing_style = "list",
            tree_style = "unicode",
            log_paging = "stream",
            log_chunk = 2,
        }
        local panels = diff.repo_log()
        for _ = 1, 4 do
            panels[1].set_page(2)
        end
        local limit =
            math.max(10, vim.api.nvim_win_get_height(panels[1].win) + 4)
        local lines = buffer_lines(panels[1].buf)
        assert.is_true(
            #lines <= limit + 1,
            "expected at most " .. limit .. " loaded rows plus a sentinel"
        )
        assert.is_true(
            panels[1].offset > 1,
            "expected older rows to be removed from the window"
        )
    end)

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
