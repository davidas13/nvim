local specs = require "specs"

vim.pack.add { specs["plenary.nvim"], specs["snacks.nvim"] }
require("snacks").setup { input = require "default.plugin.snacks.input" }

local cmdline = require "default.plugin.cmdline"

local function keys(sequence)
    vim.api.nvim_feedkeys(
        vim.api.nvim_replace_termcodes(sequence, true, false, true),
        "x",
        false
    )
end

local function close_inputs()
    for _, win in ipairs(vim.api.nvim_list_wins()) do
        local buf = vim.api.nvim_win_get_buf(win)
        if vim.bo[buf].filetype == "snacks_input" then
            vim.api.nvim_win_close(win, true)
        end
    end
end

describe("cmdline input", function()
    after_each(function()
        close_inputs()
        vim.g.cmdline_confirm = nil
        vim.g.cmdline_side = nil
    end)

    it(
        "opens a borderless input on the cmdline row without a status column",
        function()
            local win = cmdline.open "echo 1"
            assert.is_true(win:valid(), "input window should be open")
            local config = vim.api.nvim_win_get_config(win.win)
            assert.are.equal(1, config.height, "input should be one row tall")
            assert.are.equal(
                "none",
                config.border,
                "input should be borderless"
            )
            assert.are.equal(
                0,
                config.col,
                "input should start at the left edge"
            )
            assert.are.equal(
                vim.o.lines - math.max(vim.o.cmdheight, 1),
                config.row,
                "input should sit on the cmdline row"
            )
            assert.are.equal("echo 1", win:text(), "prefix should be prefilled")
            assert.are.equal(
                "",
                vim.wo[win.win].statuscolumn,
                "no status column should indent the command text"
            )
            win:close()
        end
    )

    it(
        "executes the command on confirm and records it in the cmdline history",
        function()
            cmdline.open ""
            vim.api.nvim_buf_set_lines(
                0,
                0,
                -1,
                false,
                { "let g:cmdline_confirm = 42" }
            )
            vim.api.nvim_feedkeys(
                vim.api.nvim_replace_termcodes("<CR>", true, false, true),
                "x",
                false
            )
            vim.wait(200, function()
                return vim.g.cmdline_confirm == 42
            end)
            assert.are.equal(
                42,
                vim.g.cmdline_confirm,
                "confirm should execute the buffer text"
            )
            assert.are.equal(
                "let g:cmdline_confirm = 42",
                vim.fn.histget(":", -1),
                "command should be recorded in the history"
            )
        end
    )

    it("discards the command when cancelled", function()
        local history = vim.fn.histget(":", -1)
        local win = cmdline.open ""
        vim.api.nvim_buf_set_lines(
            0,
            0,
            -1,
            false,
            { "let g:cmdline_side = 1" }
        )
        keys "<Esc><Esc>"
        vim.wait(200, function()
            return not win:valid()
        end)
        assert.is_nil(vim.g.cmdline_side, "cancel must not execute the command")
        assert.are.equal(
            history,
            vim.fn.histget(":", -1),
            "cancel must not touch the history"
        )
    end)

    it("ignores an empty command", function()
        local history = vim.fn.histget(":", -1)
        cmdline.open ""
        keys "<CR>"
        vim.wait(50)
        assert.are.equal(
            history,
            vim.fn.histget(":", -1),
            "empty input must not touch the history"
        )
    end)

    it("reports a failing command instead of raising", function()
        local messages = {}
        local notify = vim.notify
        vim.notify = function(message)
            messages[#messages + 1] = message
        end
        cmdline.open ""
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "NoSuchCommand" })
        keys "<CR>"
        vim.wait(200, function()
            return #messages > 0
        end)
        vim.notify = notify
        assert.is_truthy(
            messages[1] and messages[1]:find "NoSuchCommand",
            "the error should name the failing command"
        )
    end)

    it("opens from the colon key with the typed count as range", function()
        keys "3:"
        assert.are.equal(
            "snacks_input",
            vim.bo.filetype,
            "the colon key should open the snacks input"
        )
        assert.are.equal(
            ".,.+2",
            vim.api.nvim_get_current_line(),
            "count 3 should prefill a three line range"
        )
    end)

    it("opens from visual mode with the selected range", function()
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "one", "two", "three" })
        vim.api.nvim_win_set_cursor(0, { 1, 0 })
        keys "Vj:"
        assert.are.equal(
            "snacks_input",
            vim.bo.filetype,
            "the colon key should open the snacks input"
        )
        assert.are.equal(
            "1,2",
            vim.api.nvim_get_current_line(),
            "the selected lines should prefill the range"
        )
    end)
end)
