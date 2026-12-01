local diff = require "default.plugin.diff"
local sources = require "default.plugin.diff.sources"

describe("diff log stream keys", function()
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

    local function press(keys)
        local k = vim.api.nvim_replace_termcodes(keys, true, false, true)
        vim.api.nvim_win_call(panels[1].win, function()
            vim.cmd("normal " .. k)
            vim.api.nvim_exec_autocmds(
                "CursorMoved",
                { buffer = panels[1].buf }
            )
            vim.api.nvim_exec_autocmds(
                "WinScrolled",
                { buffer = panels[1].buf }
            )
        end)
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
        vim.fn.mkdir(repo, "p")
        write(repo .. "/file.txt", "one\n")
        run { "git", "-C", repo, "init", "-q", "-b", "main" }
        run { "git", "-C", repo, "config", "user.email", "t@example.com" }
        run { "git", "-C", repo, "config", "user.name", "Test" }
        for index = 1, 30 do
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
            log_paging = "stream",
            log_chunk = 4,
        }
        panels = diff.repo_log()
        full = sources.repo_log_graph "git"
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
