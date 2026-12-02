local diff = require "default.plugin.diff"
local sources = require "default.plugin.diff.sources"

describe("diff log stream window", function()
    local repo
    local original_cwd
    local panels

    local function write(path, text)
        local handle = assert(io.open(path, "w"))
        handle:write(text)
        handle:close()
    end

    -- Build a repo with count commits in one process. Spawning git per
    -- commit is slow enough to trip the plenary timeout.
    local function build_repo(path, count)
        vim.fn.mkdir(path, "p")
        local parts = {}
        for index = 1, count do
            local message = "commit " .. index
            local content = "revision " .. index .. "\n"
            local lines = {
                "commit refs/heads/main",
                "mark :" .. index,
                "committer Test <t@example.com> 1700000"
                    .. (300 + index)
                    .. " +0000",
                "data " .. #message,
                message,
            }
            if index > 1 then
                table.insert(lines, "from :" .. index - 1)
            end
            table.insert(lines, "M 100644 inline file.txt")
            table.insert(lines, "data " .. #content)
            table.insert(lines, content)
            table.insert(lines, "")
            table.insert(parts, table.concat(lines, "\n"))
        end
        local stream_path = vim.fn.tempname()
        write(stream_path, table.concat(parts, "\n"))
        local result = vim.system({
            "bash",
            "-c",
            "git init -q && git fast-import --quiet < "
                .. vim.fn.shellescape(stream_path),
        }, { cwd = path, text = true }):wait()
        vim.fn.delete(stream_path)
        assert.are.equal(0, result.code, vim.inspect(result.stderr))
    end

    local function buffer_lines(panel)
        return vim.api.nvim_buf_get_lines(panel.buf, 0, -1, false)
    end

    local function focus_row(panel, row)
        vim.api.nvim_win_set_cursor(panel.win, { row, 0 })
        vim.api.nvim_exec_autocmds("CursorMoved", { buffer = panel.buf })
    end

    local function assert_order(panel, full, label)
        local lines = buffer_lines(panel)
        local bad = {}
        for index, line in ipairs(lines) do
            local global_row = panel.offset + index - 1
            local expected = full[global_row] and full[global_row].label
            if expected ~= line then
                bad[#bad + 1] = global_row
            end
        end
        assert.are.equal(
            0,
            #bad,
            label
                .. ": rows "
                .. table.concat(bad, ", ")
                .. " do not match the full graph"
        )
        return lines
    end

    before_each(function()
        original_cwd = vim.fn.getcwd()
        repo = vim.fn.tempname()
        build_repo(repo, 30)
        vim.cmd.cd(repo)
        diff.setup {
            listing_style = "list",
            tree_style = "unicode",
            log_paging = "stream",
            log_chunk = 4,
        }
        panels = diff.repo_log()
        vim.api.nvim_win_set_height(panels[1].win, 10)
        panels[1].ensure_visible()
    end)

    after_each(function()
        pcall(diff.close)
        diff.setup {
            log_paging = "page",
            log_chunk = 200,
            page_size = 100,
        }
        vim.cmd.cd(original_cwd)
        vim.wait(500)
        vim.fn.delete(repo, "rf")
    end)

    it("should return the same labels for any starting row", function()
        local full = sources.repo_log_graph "git"
        local children = sources.repo_log_child_index "git"
        for first_row = 1, 6 do
            local rows = sources.repo_log_rows(
                "git",
                "unicode",
                nil,
                first_row,
                3,
                children
            )
            assert.are.equal(3, #rows, "expected three rows from " .. first_row)
            for offset = 1, 3 do
                assert.are.equal(
                    full[first_row + offset - 1].label,
                    rows[offset].label,
                    "expected row " .. first_row .. " offset " .. offset
                )
            end
        end
    end)

    it("should assign commit indexes that match full graph rows", function()
        local full = sources.repo_log_graph "git"
        local children = sources.repo_log_child_index "git"
        for first_row = 1, 6 do
            local rows = sources.repo_log_rows(
                "git",
                "unicode",
                nil,
                first_row,
                3,
                children
            )
            assert.are.equal(3, #rows, "expected three rows from " .. first_row)
            for offset = 1, 3 do
                local global_row = first_row + offset - 1
                assert.are.equal(
                    full[global_row].commit_index,
                    rows[offset].commit_index,
                    "expected commit index at row " .. global_row
                )
            end
        end
    end)

    it("should keep line commit mapping when window slides down", function()
        local panel = panels[1]
        focus_row(panel, #buffer_lines(panel))
        assert.is_true(panel.offset > 1, "expected the window to move down")
        local children = sources.repo_log_child_index "git"
        local rows = sources.repo_log_rows(
            "git",
            "unicode",
            nil,
            panel.offset,
            #buffer_lines(panel),
            children
        )
        assert.are.equal(
            #buffer_lines(panel),
            #rows,
            "expected the source window to match the buffer"
        )
        for index, item in ipairs(panel.all_items) do
            assert.are.equal(
                rows[index].commit_index,
                item.commit_index,
                "expected item commit index at buffer row " .. index
            )
        end
        for index, commit_index in ipairs(panel.line_commits) do
            assert.are.equal(
                rows[index].commit_index,
                commit_index,
                "expected line commit index at buffer row " .. index
            )
        end
    end)

    it("should keep the initial window bounded and ordered", function()
        local full = sources.repo_log_graph "git"
        local lines = assert_order(panels[1], full, "initial")
        assert.are.equal(1, panels[1].offset, "expected the first row at top")
        assert.is_true(
            #lines <= 3 * vim.api.nvim_win_get_height(panels[1].win),
            "expected the window to stay bounded"
        )
        assert.is_true(
            vim.tbl_contains(lines, "-- More --") == false,
            "expected no sentinel in smooth mode"
        )
    end)

    it("should slide the window down without changing row order", function()
        local full = sources.repo_log_graph "git"
        local panel = panels[1]
        local lines = buffer_lines(panel)
        focus_row(panel, #lines)
        assert.is_true(panel.offset > 1, "expected the window to move down")
        assert_order(panel, full, "after scrolling down")
    end)

    it("should slide the window back up without changing row order", function()
        local full = sources.repo_log_graph "git"
        local panel = panels[1]
        focus_row(panel, #buffer_lines(panel))
        local down = panel.offset
        focus_row(panel, 1)
        assert.is_true(panel.offset < down, "expected the window to move up")
        assert_order(panel, full, "after scrolling up")
    end)

    it("should fill a cache miss asynchronously", function()
        local full = sources.repo_log_graph "git"
        local panel = panels[1]
        local calls = 0
        local original = panel.prefetch
        panel.prefetch = function(start, count, on_done)
            calls = calls + 1
            original(start, count, on_done)
        end

        panel.cache_first_row = 1
        panel.cache_entries = {}
        focus_row(panel, #buffer_lines(panel))

        assert.is_true(calls > 0, "expected a prefetch after a cache miss")
        vim.wait(3000, function()
            return not panel.prefetching
        end)
        assert_order(panel, full, "after async prefetch")
    end)

    it(
        "should jump to the first and last commits from a distant window",
        function()
            local panel = panels[1]
            local function fake_rows(start, count)
                local result = {}
                for index = 1, count do
                    result[index] = {
                        label = "row " .. (start + index - 1),
                        file = "file.txt",
                        rel = "file.txt",
                    }
                end
                return result, start + count - 1 < 1000
            end
            panel.fetch_more = fake_rows
            panel.prefetch = nil
            panel.total_rows = 1000
            panel.cache_first_row = 800
            panel.cache_entries = fake_rows(800, 200)

            panel.go_top()
            assert.are.equal(1, panel.offset, "expected forced jump to row 1")
            assert.are.equal(
                "row 1",
                buffer_lines(panel)[1],
                "expected the first row to be rendered"
            )

            panel.go_bottom()
            local lines = buffer_lines(panel)
            assert.is_true(
                panel.offset > 800,
                "expected forced jump near the end"
            )
            assert.are.equal(
                "row 1000",
                lines[#lines],
                "expected the last row to be rendered"
            )
        end
    )

    it("should jump to the first and last commits", function()
        local full = sources.repo_log_graph "git"
        local panel = panels[1]
        panel.go_bottom()
        local lines = assert_order(panel, full, "at bottom")
        assert.are.equal(
            full[#full].label,
            lines[#lines],
            "expected the last commit at the bottom"
        )
        panel.go_top()
        lines = assert_order(panel, full, "at top")
        assert.are.equal(1, panel.offset, "expected the first row at top")
    end)
end)
