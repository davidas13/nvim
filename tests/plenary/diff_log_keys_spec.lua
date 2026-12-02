local diff = require "default.plugin.diff"
local sources = require "default.plugin.diff.sources"

describe("diff log stream keys", function()
    local repo
    local original_cwd
    local panels
    local full
    local original_commit_files
    local commit_files_calls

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

    local function press_in(panel, keys)
        local k = vim.api.nvim_replace_termcodes(keys, true, false, true)
        vim.api.nvim_win_call(panel.win, function()
            vim.cmd("normal " .. k)
            vim.api.nvim_exec_autocmds("CursorMoved", { buffer = panel.buf })
            vim.api.nvim_exec_autocmds("WinScrolled", { buffer = panel.buf })
        end)
    end

    local function press(keys)
        press_in(panels[1], keys)
    end

    local function buffer_lines(panel)
        return vim.api.nvim_buf_get_lines(panel.buf, 0, -1, false)
    end

    local function assert_order(label)
        local panel = panels[1]
        local lines = vim.api.nvim_buf_get_lines(panel.buf, 0, -1, false)
        for index, line in ipairs(lines) do
            local global_row = panel.offset + index - 1
            assert.are.equal(
                full[global_row] and full[global_row].label or "<none>",
                line,
                label .. ": row " .. global_row .. " out of order"
            )
        end
    end

    before_each(function()
        original_cwd = vim.fn.getcwd()
        repo = vim.fn.tempname()
        build_repo(repo, 30)
        vim.cmd.cd(repo)
        original_commit_files = sources.commit_files
        commit_files_calls = 0
        sources.commit_files = function(...)
            commit_files_calls = commit_files_calls + 1
            return original_commit_files(...)
        end
        diff.setup {
            listing_style = "list",
            tree_style = "unicode",
            log_paging = "stream",
            log_chunk = 4,
        }
        panels = diff.repo_log()
        full = sources.repo_log_graph "git"
        vim.api.nvim_win_set_height(panels[1].win, 10)
        panels[1].ensure_visible()
    end)

    after_each(function()
        sources.commit_files = original_commit_files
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

    it("should keep order while scrolling with C-e", function()
        for _ = 1, 20 do
            press "<C-e>"
        end
        assert.is_true(panels[1].offset > 1, "expected C-e to move the window")
        assert_order "C-e"
    end)

    it("should keep order while scrolling with C-d", function()
        for _ = 1, 5 do
            press "<C-d>"
        end
        assert.is_true(panels[1].offset > 1, "expected C-d to move the window")
        assert_order "C-d"
    end)

    it("should move the window with N and back with P", function()
        panels[1].set_page(2)
        local down = panels[1].offset
        assert.is_true(down > 1, "expected N to move down")
        panels[1].set_page(0)
        assert.is_true(panels[1].offset < down, "expected P to move back")
        assert_order "N and P"
    end)

    it("should jump with gg and G", function()
        panels[1].go_bottom()
        assert_order "G"
        assert.are.equal(
            full[#full].label,
            vim.api.nvim_buf_get_lines(
                panels[1].buf,
                #vim.api.nvim_buf_get_lines(panels[1].buf, 0, -1, false) - 1,
                -1,
                false
            )[1],
            "expected the last commit at the bottom"
        )
        panels[1].go_top()
        assert.are.equal(1, panels[1].offset, "expected gg at the top")
        assert_order "gg"
    end)

    it("should jump with gg and G from any row", function()
        local panel = panels[1]
        local middle = math.floor(#buffer_lines(panel) / 2)
        vim.api.nvim_win_set_cursor(panel.win, { middle, 0 })
        press "gg"
        assert.are.equal(
            1,
            vim.api.nvim_win_get_cursor(panel.win)[1],
            "expected gg to use the first row from the middle"
        )
        vim.api.nvim_win_set_cursor(panel.win, { middle, 0 })
        press "G"
        local lines = buffer_lines(panel)
        assert.are.equal(
            #lines,
            vim.api.nvim_win_get_cursor(panel.win)[1],
            "expected G to use the last row from the middle"
        )
        assert_order "gg and G from middle"
    end)

    it("should jump with gg and G from the file panel", function()
        local graph = panels[1]
        local files = panels[2]
        graph.go_bottom()
        assert.is_true(graph.offset > 1, "expected the graph to be at bottom")

        press_in(files, "gg")
        assert.are.equal(1, graph.offset, "expected gg from the file panel")
        assert.are.equal(
            1,
            vim.api.nvim_win_get_cursor(graph.win)[1],
            "expected gg from the file panel to focus the first row"
        )

        press_in(files, "G")
        local lines = buffer_lines(graph)
        assert.are.equal(
            #lines,
            vim.api.nvim_win_get_cursor(graph.win)[1],
            "expected G from the file panel to focus the last row"
        )
        assert.are.equal(
            full[#full].label,
            lines[#lines],
            "expected G from the file panel to reach the last commit"
        )
        assert_order "gg and G from file panel"
    end)

    it("should select a commit once when the cursor settles", function()
        local before = commit_files_calls
        press "j"
        assert.are.equal(
            before,
            commit_files_calls,
            "expected preview to be deferred while moving"
        )
        vim.wait(200)
        assert.are.equal(
            before + 1,
            commit_files_calls,
            "expected one commit selection after the cursor settles"
        )
    end)

    it("should step rows with n and p", function()
        press "n"
        assert.are.equal(
            2,
            vim.api.nvim_win_get_cursor(panels[1].win)[1],
            "expected n to move one row"
        )
        press "p"
        assert.are.equal(
            1,
            vim.api.nvim_win_get_cursor(panels[1].win)[1],
            "expected p to move back one row"
        )
        assert_order "n and p"
    end)
end)
