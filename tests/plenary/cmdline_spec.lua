local specs = require "specs"

vim.pack.add { specs["plenary.nvim"], specs["snacks.nvim"], specs["mini.icons"] }
require("snacks").setup { input = require "default.plugin.snacks.input" }
require("mini.icons").setup()

local cmdline = require "default.plugin.cmdline"

local function keys(sequence)
    vim.api.nvim_feedkeys(
        vim.api.nvim_replace_termcodes(sequence, true, false, true),
        "x",
        false
    )
end

local function preview_marks_for(parent)
    local found = {}
    for _, mark in
        ipairs(
            vim.api.nvim_buf_get_extmarks(parent, -1, 0, -1, { details = true })
        )
    do
        if mark[4].hl_group == "IncSearch" then
            found[#found + 1] =
                { mark[2], mark[3], mark[4].end_row, mark[4].end_col }
        end
    end
    return found
end

local function replacement_texts_for(parent)
    local found = {}
    for _, mark in
        ipairs(
            vim.api.nvim_buf_get_extmarks(parent, -1, 0, -1, { details = true })
        )
    do
        local text = (
            mark[4].conceal ~= nil
            or mark[4].hl_group == "CmdlineSubstitutePreview"
        )
                and ""
            or mark[4].virt_text and mark[4].virt_text[1][1]
        if text ~= nil then
            found[#found + 1] = {
                mark[2],
                mark[3],
                mark[4].end_row,
                mark[4].end_col,
                text,
            }
        end
    end
    table.sort(found, function(a, b)
        if a[1] ~= b[1] then
            return a[1] < b[1]
        elseif a[2] ~= b[2] then
            return a[2] < b[2]
        end
        return a[5] < b[5]
    end)
    return found
end

local function close_inputs()
    local wins = vim.api.nvim_list_wins()
    for _, win in ipairs(wins) do
        if vim.api.nvim_win_is_valid(win) then
            local buf = vim.api.nvim_win_get_buf(win)
            if
                vim.bo[buf].filetype == "snacks_input"
                or vim.b[buf].cmdline_statusline
            then
                vim.api.nvim_win_close(win, true)
            end
        end
    end
    vim.o.cmdheight = 1
end

local function statusline_window()
    for _, win in ipairs(vim.api.nvim_list_wins()) do
        if vim.b[vim.api.nvim_win_get_buf(win)].cmdline_statusline then
            return win
        end
    end
end

describe("cmdline input", function()
    after_each(function()
        close_inputs()
        if vim.bo.filetype == "messages" then
            vim.cmd "close"
        end
        vim.g.cmdline_confirm = nil
        vim.g.cmdline_side = nil
        cmdline.config.symbol_style = "icon"
    end)

    it(
        "opens a borderless input on the cmdline row without a status column",
        function()
            local win = cmdline.open "echo 1"
            assert.is_true(win:valid(), "input window should be open")
            assert.are.equal(
                0,
                vim.o.cmdheight,
                "cmdheight should drop so the bottom rows are free"
            )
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
                vim.o.lines - 1,
                config.row,
                "input should sit on the last row"
            )
            assert.are.equal("echo 1", win:text(), "prefix should be prefilled")
            assert.are.equal(
                "%#SnacksInputTitle#: ",
                vim.wo[win.win].statuscolumn,
                "the colon symbol should lead the command text"
            )
            win:close()
            assert.are.equal(
                1,
                vim.o.cmdheight,
                "cmdheight should be restored after the input closes"
            )
            assert.is_nil(
                statusline_window(),
                "the mirrored statusline should close with the input"
            )
        end
    )

    it("mirrors the parent statusline one row above the input", function()
        local parent = vim.api.nvim_get_current_win()
        local saved_statusline = vim.wo[parent].statusline
        vim.wo[parent].statusline = "TESTBAR"
        local win = cmdline.open ""
        local statusline = statusline_window()
        assert.is_not_nil(statusline, "a statusline window should be open")
        local config = vim.api.nvim_win_get_config(statusline)
        assert.are.equal(
            1,
            config.height,
            "the statusline should be one row tall"
        )
        assert.are.equal(
            vim.o.lines - 2,
            config.row,
            "the statusline should sit right above the input"
        )
        assert.is_false(
            config.focusable,
            "the statusline should not take focus"
        )
        assert.are.same(
            { "TESTBAR" },
            vim.api.nvim_buf_get_lines(
                vim.api.nvim_win_get_buf(statusline),
                0,
                -1,
                false
            ),
            "the statusline text should be mirrored"
        )
        vim.wo[parent].statusline = saved_statusline
        win:close()
    end)

    it("shows a symbol for the command being typed", function()
        local win = cmdline.open ""

        local function symbol(line)
            vim.api.nvim_buf_set_lines(win.buf, 0, -1, false, { line })
            vim.api.nvim_exec_autocmds("TextChangedI", { buffer = win.buf })
            return vim.wo[win.win].statuscolumn
        end

        assert.are.equal(
            "%#SnacksInputTitle#: ",
            vim.wo[win.win].statuscolumn,
            "an empty command keeps the colon"
        )
        assert.are.equal(
            "%#SnacksInputTitle#? ",
            symbol "help foo",
            "help should use the question mark"
        )
        assert.are.equal(
            "%#SnacksInputTitle#"
                .. require("mini.icons").get("filetype", "lua")
                .. " ",
            symbol "lua print(1)",
            "lua should use the lua filetype icon"
        )
        assert.are.equal(
            "%#SnacksInputTitle#"
                .. require("mini.icons").get("file", "file")
                .. " ",
            symbol "e tests/pl",
            "a path context should use the file icon"
        )
        assert.are.equal(
            "%#SnacksInputTitle#⚙ ",
            symbol "set nu",
            "an option context should use the option symbol"
        )
        cmdline.config.symbol_style = "ascii"
        assert.are.equal(
            "%#SnacksInputTitle#: ",
            symbol "lua print(1)",
            "ascii style should always keep the colon"
        )
    end)

    it("completes against the whole command line", function()
        local win = cmdline.open ""

        local function complete(line)
            vim.api.nvim_buf_set_lines(win.buf, 0, -1, false, { line })
            vim.api.nvim_win_set_cursor(win.win, { 1, #line })
            local start = cmdline.complete(1, "")
            return cmdline.complete(0, line:sub(start + 1)), start
        end

        local items, start = complete "lua vim."
        assert.are.equal(4, start, "completion should start after the command")
        assert.is_true(
            vim.tbl_contains(items, "vim.api"),
            "lua fields should keep their table prefix"
        )
        items = complete "e tests/pl"
        assert.is_true(
            vim.tbl_contains(items, "tests/plenary/"),
            "paths should complete"
        )
        items = complete "help api"
        assert.is_true(
            vim.tbl_contains(items, "api"),
            "help tags should complete"
        )
        items = complete "lu"
        assert.is_true(
            vim.tbl_contains(items, "lua"),
            "commands should complete"
        )
    end)

    it("opens the message history in an editable buffer", function()
        vim.api.nvim_echo({ { "cmdline-message-marker" } }, true, {})
        local windows = #vim.api.nvim_list_wins()
        cmdline.messages()
        assert.are.equal(
            windows + 1,
            #vim.api.nvim_list_wins(),
            "the message view should open in a split"
        )
        assert.are.equal(
            "nofile",
            vim.bo.buftype,
            "the message view should be a scratch buffer"
        )
        assert.is_true(vim.bo.modifiable, "the message view should be editable")
        local text =
            table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
        assert.is_truthy(
            text:find("cmdline-message-marker", 1, true),
            "the buffer should hold the message history"
        )
        vim.cmd "close"
    end)

    it("routes a typed messages command to the message buffer", function()
        cmdline.open ""
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "messages" })
        keys "<CR>"
        vim.wait(200, function()
            return vim.bo.filetype == "messages"
        end)
        assert.are.equal(
            "messages",
            vim.bo.filetype,
            "typed :messages should open the message buffer"
        )
        assert.are.equal(
            "nofile",
            vim.bo.buftype,
            "the message buffer should be a scratch buffer"
        )
    end)

    it("routes the messages abbreviation to the message buffer", function()
        cmdline.open ""
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "mes" })
        keys "<CR>"
        vim.wait(200, function()
            return vim.bo.filetype == "messages"
        end)
        assert.are.equal(
            "messages",
            vim.bo.filetype,
            ":mes should open the message buffer like :messages"
        )
    end)

    it("navigates the native command history", function()
        vim.fn.histadd(":", "lua print(99)")
        vim.fn.histadd(":", "help options")
        local win = cmdline.open ""
        vim.api.nvim_buf_set_lines(win.buf, 0, -1, false, { "ec" })

        keys "<PageUp>"
        assert.are.equal(
            "help options",
            vim.api.nvim_get_current_line(),
            "pageup should recall the newest entry regardless of prefix"
        )
        assert.are.equal(
            "%#SnacksInputTitle#? ",
            vim.wo[win.win].statuscolumn,
            "the symbol should follow the recalled command"
        )
        keys "<PageUp>"
        assert.are.equal(
            "lua print(99)",
            vim.api.nvim_get_current_line(),
            "pageup again should recall the older entry"
        )
        assert.are.equal(
            "%#SnacksInputTitle#"
                .. require("mini.icons").get("filetype", "lua")
                .. " ",
            vim.wo[win.win].statuscolumn,
            "the symbol should follow to the lua glyph"
        )
        keys "<PageDown>"
        assert.are.equal(
            "help options",
            vim.api.nvim_get_current_line(),
            "pagedown should return to the newer entry"
        )
        keys "<PageDown>"
        assert.are.equal(
            "ec",
            vim.api.nvim_get_current_line(),
            "pagedown past the newest should restore the typed line"
        )

        vim.api.nvim_buf_set_lines(win.buf, 0, -1, false, { "hel" })
        keys "<Up>"
        assert.are.equal(
            "help options",
            vim.api.nvim_get_current_line(),
            "up should search history by the typed prefix"
        )
        keys "<Down>"
        assert.are.equal(
            "hel",
            vim.api.nvim_get_current_line(),
            "down past the match should restore the typed prefix"
        )
    end)

    it("keeps the original prefix on repeated Up", function()
        vim.fn.histadd(":", "helmet one")
        vim.fn.histadd(":", "lua noise()")
        vim.fn.histadd(":", "helmet two")
        local win = cmdline.open ""
        vim.api.nvim_buf_set_lines(win.buf, 0, -1, false, { "helm" })
        keys "<Up>"
        assert.are.equal(
            "helmet two",
            vim.api.nvim_get_current_line(),
            "up should find the newest entry matching the typed prefix"
        )
        keys "<Up>"
        assert.are.equal(
            "helmet one",
            vim.api.nvim_get_current_line(),
            "a second up should keep searching with the typed prefix"
        )
    end)

    it("previews a search address that contains spaces", function()
        vim.api.nvim_buf_set_lines(
            0,
            0,
            -1,
            false,
            { "x", "local function a", "c" }
        )
        local parent = vim.api.nvim_get_current_buf()
        cmdline.open ""
        vim.api.nvim_buf_set_lines(
            0,
            0,
            -1,
            false,
            { "/local function/,$s/local" }
        )
        vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
        assert.are.same(
            { { 1, 0, 1, 5 } },
            preview_marks_for(parent),
            "spaces inside the search address must stay in the pattern"
        )
    end)

    it("skips a search address match on the current line", function()
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "foo", "x", "foo" })
        local parent = vim.api.nvim_get_current_buf()
        cmdline.open ""
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "/foo/,$s/foo" })
        vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
        assert.are.same(
            { { 2, 0, 2, 3 } },
            preview_marks_for(parent),
            "the current line is skipped, as the / address documents"
        )
    end)

    it("resolves a dot range in the parent window for the peek", function()
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "a", "b", "c", "d", "e" })
        local parent = vim.api.nvim_get_current_buf()
        vim.api.nvim_win_set_cursor(0, { 2, 0 })
        cmdline.open ""
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { ".,+1d" })
        vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
        local found = {}
        for _, mark in
            ipairs(
                vim.api.nvim_buf_get_extmarks(
                    parent,
                    -1,
                    0,
                    -1,
                    { details = true }
                )
            )
        do
            if mark[4].hl_group == "CmdlineRangePeek" then
                found[#found + 1] = mark[2]
            end
        end
        assert.are.same(
            { 1, 2 },
            found,
            "dot should resolve against the parent cursor, not the prompt"
        )
    end)

    it(
        "moves the cursor with C-a C-b and C-e like the native cmdline",
        function()
            local win = cmdline.open ""
            vim.api.nvim_buf_set_lines(win.buf, 0, -1, false, { "hello world" })
            vim.api.nvim_win_set_cursor(win.win, { 1, 5 })

            keys "<C-e>"
            -- The x feedkeys exit insert mode afterwards, which pulls the
            -- cursor one cell back from the insertion end position.
            assert.are.equal(
                10,
                vim.api.nvim_win_get_cursor(win.win)[2],
                "C-e should move the cursor to the end of the line"
            )
            keys "<C-b>"
            assert.are.equal(
                0,
                vim.api.nvim_win_get_cursor(win.win)[2],
                "C-b should move the cursor to the start of the line"
            )
            vim.api.nvim_win_set_cursor(win.win, { 1, 5 })
            keys "<C-a>"
            assert.are.equal(
                0,
                vim.api.nvim_win_get_cursor(win.win)[2],
                "C-a should move the cursor to the start of the line"
            )
        end
    )

    it("cancels from insert mode with a single Esc", function()
        cmdline.open ""
        vim.api.nvim_buf_set_lines(
            0,
            0,
            -1,
            false,
            { "let g:cmdline_side = 1" }
        )
        keys "i<Esc>"
        assert.are.equal(
            "snacks_input",
            vim.bo.filetype,
            "the first Esc should keep the input open in Normal mode"
        )
        assert.are.equal(
            "n",
            vim.fn.mode(),
            "the first Esc should leave Insert for Normal editing"
        )
        keys "<Esc>"
        vim.wait(200, function()
            return vim.bo.filetype ~= "snacks_input"
        end)
        assert.is_true(
            vim.bo.filetype ~= "snacks_input",
            "the second Esc in Normal mode should close the input, actual: "
                .. vim.bo.filetype
        )
        assert.is_nil(vim.g.cmdline_side, "cancel must not execute the command")
    end)

    it("edits the command in Normal and Visual mode", function()
        cmdline.open ""
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "echo hello" })
        vim.api.nvim_win_set_cursor(0, { 1, 0 })
        -- Normalize the mode in headless runs: enter Insert, then leave it
        -- with Esc, so the following keys run in Normal mode.
        keys "i<Esc>"
        vim.wait(100)
        keys "wdw"
        assert.are.equal(
            "echo ",
            vim.api.nvim_get_current_line(),
            "Normal-mode w then dw should delete the second word"
        )
        -- Visual mode inside the prompt selects and deletes the line.
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "abc" })
        vim.api.nvim_win_set_cursor(0, { 1, 0 })
        keys "v$d"
        assert.are.equal(
            "",
            vim.api.nvim_get_current_line(),
            "Visual selection inside the prompt should work"
        )
        -- Yank in Normal mode and put it back.
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "echo" })
        keys "yyp"
        assert.are.equal(
            "echo\necho",
            table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"),
            "yyp should duplicate the line inside the prompt"
        )
    end)

    it("asks for confirmation on each match with the c flag", function()
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "foo foo foo" })
        cmdline.open ""
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "%s/foo/FOO/gc" })
        -- Confirm the input, wait for the scheduled callback to queue the
        -- cmdline, then queue the answers so both process in one batch.
        vim.api.nvim_feedkeys(
            vim.api.nvim_replace_termcodes("<CR>", true, false, true),
            "x",
            false
        )
        vim.wait(200, function()
            return vim.bo.filetype ~= "snacks_input"
        end)
        vim.api.nvim_feedkeys("yny", "mt", false)
        vim.api.nvim_feedkeys("", "x", false)
        assert.are.same(
            { "FOO foo FOO" },
            vim.api.nvim_buf_get_lines(0, 0, -1, false),
            "y answers should substitute only the confirmed matches"
        )
    end)

    it("maps C-c to cancel like the native cmdline", function()
        local win = cmdline.open ""
        local found
        for _, mode in ipairs { "n", "i" } do
            for _, map in ipairs(vim.api.nvim_buf_get_keymap(0, mode)) do
                if map.lhs:lower() == "<c-c>" then
                    found = map
                end
            end
        end
        assert.is_truthy(found, "C-c should be mapped in the input")
        -- feedkeys treats C-c as an interrupt, so the mapping is invoked here.
        local ok, err = pcall(found.callback, {})
        assert.is_true(
            ok,
            "the cancel action should not error: " .. tostring(err)
        )
        vim.wait(200, function()
            return not win:valid()
        end)
        assert.is_falsy(win:valid(), "cancel should close the input")
        assert.is_nil(vim.g.cmdline_side, "cancel must not execute a command")
    end)

    it(
        "inserts registers and parent objects with C-r in insert mode",
        function()
            vim.fn.setreg("a", "REG_A_TEXT")
            local parent = vim.api.nvim_create_buf(false, true)
            vim.api.nvim_buf_set_name(parent, "cmdline-parent.txt")
            vim.api.nvim_win_set_buf(0, parent)
            vim.api.nvim_buf_set_lines(
                parent,
                0,
                -1,
                false,
                { "edit somefile" }
            )
            vim.api.nvim_win_set_cursor(0, { 1, 10 })
            cmdline.open ""
            vim.api.nvim_buf_set_lines(0, 0, -1, false, { "echo " })
            vim.api.nvim_win_set_cursor(0, { 1, 5 })

            keys "i<C-r>a"
            assert.are.equal(
                "echo REG_A_TEXT",
                vim.api.nvim_get_current_line(),
                "C-r a should insert the named register text"
            )
            -- The x feedkeys leave insert mode between calls, so re-enter
            -- at the end of the line for each following insertion.
            keys "A<C-r>%"
            assert.are.equal(
                "echo REG_A_TEXTcmdline-parent.txt",
                vim.api.nvim_get_current_line(),
                "C-r % should insert the parent buffer name"
            )
            keys "A<C-r><C-w>"
            assert.are.equal(
                "echo REG_A_TEXTcmdline-parent.txtsomefile",
                vim.api.nvim_get_current_line(),
                "C-r CTRL-W should insert the word under the parent cursor"
            )
        end
    )

    it(
        "completes with C-l, lists with C-d, and inserts all with C-a",
        function()
            local win = cmdline.open ""
            vim.api.nvim_buf_set_lines(win.buf, 0, -1, false, { "e tests/pl" })
            vim.api.nvim_win_set_cursor(win.win, { 1, 10 })

            keys "i<C-l>"
            assert.are.equal(
                "e tests/plenary/",
                vim.api.nvim_get_current_line(),
                "C-l should insert the longest common match part"
            )

            local messages = {}
            local notify = vim.notify
            vim.notify = function(message)
                messages[#messages + 1] = message
            end
            vim.api.nvim_buf_set_lines(win.buf, 0, -1, false, { "e tests/pl" })
            vim.api.nvim_win_set_cursor(win.win, { 1, 10 })
            keys "i<C-d>"
            vim.notify = notify
            assert.is_truthy(
                messages[1] and messages[1]:find("plenary", 1, true),
                "C-d should list the matches, got: " .. vim.inspect(messages)
            )

            vim.api.nvim_buf_set_lines(win.buf, 0, -1, false, { "ech" })
            vim.api.nvim_win_set_cursor(win.win, { 1, 3 })
            keys "i<C-a>"
            local all_matches = vim.api.nvim_get_current_line()
            assert.is_true(
                all_matches:find("echo echoerr echohl", 1, true) == 1,
                "C-a should insert all matches in place of the pattern, got: "
                    .. all_matches
            )
        end
    )

    it("confirms from visual mode", function()
        cmdline.open ""
        vim.api.nvim_buf_set_lines(
            0,
            0,
            -1,
            false,
            { "let g:cmdline_confirm = 7" }
        )
        keys "V<CR>"
        vim.wait(200, function()
            return vim.g.cmdline_confirm == 7
        end)
        assert.are.equal(
            7,
            vim.g.cmdline_confirm,
            "CR in visual mode should confirm the line"
        )
    end)

    it("does not error on a text change after the input closes", function()
        local win = cmdline.open ""
        local callbacks = vim.api.nvim_get_autocmds {
            event = "TextChangedI",
            buffer = win.buf,
        }
        win:close()
        -- Snacks clears win.buf before the buffer is gone, so a TextChanged
        -- from the teardown still fires our callback with no buffer left.
        for _, autocmd in ipairs(callbacks) do
            local ok, err = pcall(autocmd.callback, {})
            assert.is_true(
                ok,
                "callback after close should not error: " .. tostring(err)
            )
        end
    end)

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

    it("discards the command when cancelled but keeps it in history", function()
        local win = cmdline.open ""
        vim.api.nvim_buf_set_lines(
            0,
            0,
            -1,
            false,
            { "let g:cmdline_side = 1" }
        )
        vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
        keys "<Esc><Esc>"
        vim.wait(200, function()
            return vim.fn.histget(":", -1) == "let g:cmdline_side = 1"
        end)
        assert.is_nil(vim.g.cmdline_side, "cancel must not execute the command")
        assert.are.equal(
            "let g:cmdline_side = 1",
            vim.fn.histget(":", -1),
            "a cancelled line should enter history like the native cmdline"
        )
        assert.are.equal(1, vim.o.cmdheight, "cancel must restore cmdheight")
    end)

    it("refuses to execute a multiline prompt", function()
        local messages = {}
        local notify = vim.notify
        vim.notify = function(message, level)
            messages[#messages + 1] = { message, level }
        end
        cmdline.open ""
        vim.api.nvim_buf_set_lines(
            0,
            0,
            -1,
            false,
            { "let g:cmdline_one = 1", "let g:cmdline_two = 2" }
        )
        keys "<CR>"
        vim.wait(200, function()
            return #messages > 0
        end)
        vim.notify = notify
        assert.is_nil(
            vim.g.cmdline_one,
            "no fragment of a multiline command should execute, first line ran"
        )
        assert.is_nil(
            vim.g.cmdline_two,
            "no fragment of a multiline command should execute, second line ran"
        )
        assert.is_truthy(
            messages[1] and messages[1][1]:find("multiline", 1, true),
            "the refusal should warn about the multiline command"
        )
    end)

    it("runs the suffix after a diverted messages bar", function()
        cmdline.open ""
        vim.api.nvim_buf_set_lines(
            0,
            0,
            -1,
            false,
            { "messages | let g:cmdline_suffix = 5" }
        )
        keys "<CR>"
        vim.wait(200, function()
            return vim.g.cmdline_suffix == 5
        end)
        assert.are.equal(
            5,
            vim.g.cmdline_suffix,
            "the command after the bar should run after the diversion"
        )
        vim.g.cmdline_suffix = nil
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

    it("reports a failing command in the message area", function()
        cmdline.open ""
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "NoSuchCommand" })
        keys "<CR>"
        vim.wait(200, function()
            local output = vim.api.nvim_exec2("messages", { output = true }).output
                or ""
            return output:find("NoSuchCommand", 1, true) ~= nil
        end)
        local output = vim.api.nvim_exec2("messages", { output = true }).output
            or ""
        assert.is_truthy(
            output:find("NoSuchCommand", 1, true),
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

    it("opens from visual mode with the visual marks as range", function()
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "one", "two", "three" })
        vim.api.nvim_win_set_cursor(0, { 1, 0 })
        keys "Vj:"
        assert.are.equal(
            "snacks_input",
            vim.bo.filetype,
            "the colon key should open the snacks input"
        )
        assert.are.equal(
            "'<,'>",
            vim.api.nvim_get_current_line(),
            "the visual marks should prefill the range like the native cmdline"
        )
    end)

    it("keeps the selection highlighted while the input is open", function()
        vim.api.nvim_buf_set_lines(
            0,
            0,
            -1,
            false,
            { "foo one", "foo two", "foo three" }
        )
        local parent = vim.api.nvim_get_current_buf()
        vim.api.nvim_win_set_cursor(0, { 1, 0 })
        keys "Vj:"
        vim.wait(200, function()
            return vim.bo.filetype == "snacks_input"
        end)

        local function visual_marks()
            local found = {}
            for _, mark in
                ipairs(
                    vim.api.nvim_buf_get_extmarks(
                        parent,
                        -1,
                        0,
                        -1,
                        { details = true }
                    )
                )
            do
                if mark[4].hl_group == "Visual" then
                    found[#found + 1] =
                        { mark[2], mark[3], mark[4].end_row, mark[4].end_col }
                end
            end
            return found
        end

        assert.are.same(
            { { 0, 0, 0, 7 }, { 1, 0, 1, 7 } },
            visual_marks(),
            "both selected lines should carry the Visual highlight"
        )

        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "'<,'>s/foo/FOO/" })
        keys "<CR>"
        vim.wait(200, function()
            return vim.api.nvim_buf_get_lines(parent, 0, 1, false)[1]
                == "FOO one"
        end)
        assert.are.same(
            {},
            visual_marks(),
            "the highlight should clear once the input closes"
        )
    end)

    it("highlights charwise and blockwise selections precisely", function()
        vim.api.nvim_buf_set_lines(
            0,
            0,
            -1,
            false,
            { "foo one", "foo two", "foo three" }
        )
        local parent = vim.api.nvim_get_current_buf()
        vim.api.nvim_win_set_cursor(0, { 1, 0 })
        keys "ve:"
        vim.wait(200, function()
            return vim.bo.filetype == "snacks_input"
        end)
        local function visual_marks()
            local found = {}
            for _, mark in
                ipairs(
                    vim.api.nvim_buf_get_extmarks(
                        parent,
                        -1,
                        0,
                        -1,
                        { details = true }
                    )
                )
            do
                if mark[4].hl_group == "Visual" then
                    found[#found + 1] =
                        { mark[2], mark[3], mark[4].end_row, mark[4].end_col }
                end
            end
            return found
        end
        assert.are.same(
            { { 0, 0, 0, 3 } },
            visual_marks(),
            "a charwise word should highlight exactly the word"
        )

        keys "<Esc><Esc>"
        vim.wait(200, function()
            return vim.bo.filetype ~= "snacks_input"
        end)
        vim.api.nvim_win_set_cursor(0, { 1, 0 })
        keys "<C-v>lj:"
        vim.wait(200, function()
            return vim.bo.filetype == "snacks_input"
        end)
        assert.are.same(
            { { 0, 0, 0, 2 }, { 1, 0, 1, 2 } },
            visual_marks(),
            "a blockwise selection should highlight the same columns per line"
        )
    end)

    it(
        "previews substitute matches in the selected range while typing",
        function()
            vim.api.nvim_buf_set_lines(0, 0, -1, false, {
                "local a local b",
                "local c",
                "local d",
            })
            local parent = vim.api.nvim_get_current_buf()
            vim.api.nvim_win_set_cursor(0, { 1, 0 })
            keys "Vj:"
            vim.wait(200, function()
                return vim.bo.filetype == "snacks_input"
            end)

            local function preview_marks()
                local found = {}
                for _, mark in
                    ipairs(
                        vim.api.nvim_buf_get_extmarks(
                            parent,
                            -1,
                            0,
                            -1,
                            { details = true }
                        )
                    )
                do
                    if mark[4].hl_group == "IncSearch" then
                        found[#found + 1] = {
                            mark[2],
                            mark[3],
                            mark[4].end_row,
                            mark[4].end_col,
                        }
                    end
                end
                return found
            end

            vim.api.nvim_buf_set_lines(0, 0, -1, false, { "'<,'>s,local" })
            vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
            assert.are.same(
                { { 0, 0, 0, 5 }, { 0, 8, 0, 13 }, { 1, 0, 1, 5 } },
                preview_marks(),
                "typed pattern matches inside the range should highlight"
            )

            vim.api.nvim_buf_set_lines(0, 0, -1, false, { "'<,'>s,local," })
            vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
            local function replacement_marks()
                local found = {}
                for _, mark in
                    ipairs(
                        vim.api.nvim_buf_get_extmarks(
                            parent,
                            -1,
                            0,
                            -1,
                            { details = true }
                        )
                    )
                do
                    local text = (
                        mark[4].conceal ~= nil
                        or mark[4].hl_group == "CmdlineSubstitutePreview"
                    )
                            and ""
                        or mark[4].virt_text and mark[4].virt_text[1][1]
                    if text ~= nil then
                        found[#found + 1] = {
                            mark[2],
                            mark[3],
                            mark[4].end_row,
                            mark[4].end_col,
                            text,
                        }
                    end
                end
                table.sort(found, function(a, b)
                    if a[1] ~= b[1] then
                        return a[1] < b[1]
                    elseif a[2] ~= b[2] then
                        return a[2] < b[2]
                    end
                    return a[5] < b[5]
                end)
                return found
            end
            assert.are.same(
                { { 0, 0, 0, 5, "" }, { 1, 0, 1, 5, "" } },
                replacement_marks(),
                "an empty replacement should hide the first match per line"
            )

            vim.api.nvim_buf_set_lines(
                0,
                0,
                -1,
                false,
                { "'<,'>s,local,LOKAL" }
            )
            vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
            assert.are.same(
                {
                    { 0, 0, 0, 5, "" },
                    { 0, 0, 0, 5, "LOKAL" },
                    { 1, 0, 1, 5, "" },
                    { 1, 0, 1, 5, "LOKAL" },
                },
                replacement_marks(),
                "only the first match per line should preview the replacement"
            )

            vim.api.nvim_buf_set_lines(
                0,
                0,
                -1,
                false,
                { "'<,'>s,local,LOKAL,g" }
            )
            vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
            assert.are.same(
                {
                    { 0, 0, 0, 5, "" },
                    { 0, 0, 0, 5, "LOKAL" },
                    { 0, 8, 0, 13, "" },
                    { 0, 8, 0, 13, "LOKAL" },
                    { 1, 0, 1, 5, "" },
                    { 1, 0, 1, 5, "LOKAL" },
                },
                replacement_marks(),
                "the g flag should preview the replacement on every match"
            )

            vim.api.nvim_buf_set_lines(0, 0, -1, false, { "'<,'>s/(local" })
            vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
            assert.are.same(
                {},
                preview_marks(),
                "an invalid regex should clear the preview without erroring"
            )

            keys "<Esc><Esc>"
            vim.wait(200, function()
                return vim.bo.filetype ~= "snacks_input"
            end)
            assert.are.same(
                {},
                preview_marks(),
                "the preview should clear when the input closes"
            )
        end
    )

    it("previews substitute matches over the whole buffer for %s", function()
        vim.api.nvim_buf_set_lines(0, 0, -1, false, {
            "local a",
            "x local b",
        })
        local parent = vim.api.nvim_get_current_buf()
        cmdline.open ""
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "%s/local" })
        vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
        local found = {}
        for _, mark in
            ipairs(
                vim.api.nvim_buf_get_extmarks(
                    parent,
                    -1,
                    0,
                    -1,
                    { details = true }
                )
            )
        do
            if mark[4].hl_group == "IncSearch" then
                found[#found + 1] =
                    { mark[2], mark[3], mark[4].end_row, mark[4].end_col }
            end
        end
        assert.are.same(
            { { 0, 0, 0, 5 }, { 1, 2, 1, 7 } },
            found,
            "a % range should preview matches on every line"
        )
    end)

    it("previews matches honoring ignorecase and the i flag", function()
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "FOO foo Foo" })
        local parent = vim.api.nvim_get_current_buf()
        local saved_ignorecase = vim.o.ignorecase
        local saved_smartcase = vim.o.smartcase
        vim.o.ignorecase = true
        vim.o.smartcase = false
        cmdline.open ""
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "%s/foo" })
        vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
        assert.are.same(
            { { 0, 0, 0, 3 }, { 0, 4, 0, 7 }, { 0, 8, 0, 11 } },
            preview_marks_for(parent),
            "ignorecase should match every case variant"
        )
        vim.o.ignorecase = false
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "%s/foo/X/gi" })
        vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
        assert.are.same(
            {
                { 0, 0, 0, 3, "" },
                { 0, 0, 0, 3, "X" },
                { 0, 4, 0, 7, "" },
                { 0, 4, 0, 7, "X" },
                { 0, 8, 0, 11, "" },
                { 0, 8, 0, 11, "X" },
            },
            replacement_texts_for(parent),
            "the i flag should match every case variant"
        )
        vim.o.ignorecase = saved_ignorecase
        vim.o.smartcase = saved_smartcase
    end)

    it("previews capture groups and case folds in the replacement", function()
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "local a local b" })
        local parent = vim.api.nvim_get_current_buf()
        cmdline.open ""
        vim.api.nvim_buf_set_lines(
            0,
            0,
            -1,
            false,
            { [[%s/\(local\) \(a\)/[\2|\1]/]] }
        )
        vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
        -- The replacement is longer than the match, so it splits into an
        -- overlay head that fits the match and an inline tail that shifts
        -- the following text instead of covering it.
        assert.are.same(
            {
                { 0, 0, 0, 7, "" },
                { 0, 0, 0, 7, "[a|loca" },
                { 0, 7, 0, 7, "l]" },
            },
            replacement_texts_for(parent),
            "group references should expand in the preview"
        )
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "say hello world" })
        vim.api.nvim_buf_set_lines(parent, 0, -1, false, { "say hello world" })
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { [[%s/\(hello\)/\u\1/]] })
        vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
        assert.are.same(
            { { 0, 4, 0, 9, "" }, { 0, 4, 0, 9, "Hello" } },
            replacement_texts_for(parent),
            "\\u should uppercase the next character in the preview"
        )
    end)

    it("previews tilde as the previous replacement", function()
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "foo bar" })
        local parent = vim.api.nvim_get_current_buf()
        cmdline.open ""
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "%s,foo,XXX," })
        keys "<CR>"
        vim.wait(200, function()
            return vim.api.nvim_buf_get_lines(parent, 0, 1, false)[1]
                == "XXX bar"
        end)
        cmdline.open ""
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "%s,bar,~," })
        vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
        assert.are.same(
            { { 0, 4, 0, 7, "" }, { 0, 4, 0, 7, "XXX" } },
            replacement_texts_for(parent),
            "tilde should preview the previous replacement text"
        )
    end)

    it("previews an empty pattern from the search register", function()
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "foo bar foo" })
        local parent = vim.api.nvim_get_current_buf()
        local saved_search = vim.fn.getreg "/"
        vim.fn.setreg("/", "bar")
        cmdline.open ""
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "%s//BAZ" })
        vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
        assert.are.same(
            { { 0, 4, 0, 7, "" }, { 0, 4, 0, 7, "BAZ" } },
            replacement_texts_for(parent),
            "an empty pattern should preview the search register pattern"
        )
        vim.fn.setreg("/", saved_search)
    end)

    it("does not match anchors in the middle of a line", function()
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "foobarbar" })
        local parent = vim.api.nvim_get_current_buf()
        cmdline.open ""
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "%s/foo\\|^bar" })
        vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
        assert.are.same(
            { { 0, 0, 0, 3 } },
            preview_marks_for(parent),
            "^ should only match at the real start of the line"
        )
    end)

    it("honors gdefault, the n flag, and a count after flags", function()
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "foo foo" })
        local parent = vim.api.nvim_get_current_buf()
        local saved_gdefault = vim.o.gdefault
        vim.o.gdefault = true
        cmdline.open ""
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "%s,foo,FOO," })
        vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
        assert.are.same(
            {
                { 0, 0, 0, 3, "" },
                { 0, 0, 0, 3, "FOO" },
                { 0, 4, 0, 7, "" },
                { 0, 4, 0, 7, "FOO" },
            },
            replacement_texts_for(parent),
            "gdefault should preview every match without the g flag"
        )
        vim.o.gdefault = saved_gdefault

        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "%s,foo,FOO,n" })
        vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
        assert.are.same(
            {},
            replacement_texts_for(parent),
            "the n flag should suppress the replacement preview"
        )
        assert.are.same(
            { { 0, 0, 0, 3 }, { 0, 4, 0, 7 } },
            preview_marks_for(parent),
            "the n flag should still highlight the pattern matches"
        )
    end)

    it("limits the preview by a count after the flags", function()
        vim.api.nvim_buf_set_lines(
            0,
            0,
            -1,
            false,
            { "a", "a", "a", "a", "a", "a" }
        )
        local parent = vim.api.nvim_get_current_buf()
        cmdline.open ""
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "2,3s/a/X/2" })
        vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
        assert.are.same(
            {
                { 2, 0, 2, 1, "" },
                { 2, 0, 2, 1, "X" },
                { 3, 0, 3, 1, "" },
                { 3, 0, 3, 1, "X" },
            },
            replacement_texts_for(parent),
            "count 2 after flags should preview lines 3 and 4"
        )
    end)

    it(
        "substitutes on the selection and recalls the marks range on a new selection",
        function()
            vim.api.nvim_buf_set_lines(0, 0, -1, false, {
                "foo one",
                "foo two",
                "foo three",
                "foo four",
            })
            vim.api.nvim_win_set_cursor(0, { 1, 0 })
            keys "Vj:"
            vim.api.nvim_buf_set_lines(0, 0, -1, false, { "'<,'>s/foo/FOO/" })
            keys "<CR>"
            vim.wait(200, function()
                return vim.api.nvim_buf_get_lines(0, 0, 1, false)[1]
                    == "FOO one"
            end)
            assert.are.same(
                { "FOO one", "FOO two", "foo three", "foo four" },
                vim.api.nvim_buf_get_lines(0, 0, -1, false),
                "the substitute should only touch the selected lines"
            )
            assert.are.equal(
                "'<,'>s/foo/FOO/",
                vim.fn.histget(":", -1),
                "history should keep the marks range, not typed line numbers"
            )

            vim.api.nvim_win_set_cursor(0, { 3, 0 })
            keys "Vj:"
            vim.api.nvim_buf_set_lines(0, 0, -1, false, { "" })
            keys "<Up>"
            assert.are.equal(
                "'<,'>s/foo/FOO/",
                vim.api.nvim_get_current_line(),
                "up should recall the substitute with its marks range"
            )
            keys "<CR>"
            vim.wait(200, function()
                return vim.api.nvim_buf_get_lines(0, 2, 3, false)[1]
                    == "FOO three"
            end)
            assert.are.same(
                { "FOO one", "FOO two", "FOO three", "FOO four" },
                vim.api.nvim_buf_get_lines(0, 0, -1, false),
                "the recalled substitute should apply to the new selection"
            )
        end
    )

    it(
        "routes a visual-range messages command to the message buffer",
        function()
            vim.api.nvim_buf_set_lines(0, 0, -1, false, { "one", "two" })
            vim.api.nvim_win_set_cursor(0, { 1, 0 })
            keys "Vj:"
            vim.api.nvim_buf_set_lines(0, 0, -1, false, { "'<,'>messages" })
            keys "<CR>"
            vim.wait(200, function()
                return vim.bo.filetype == "messages"
            end)
            assert.are.equal(
                "messages",
                vim.bo.filetype,
                "a marks range should not stop the messages routing"
            )
        end
    )

    it("highlights empty lines inside the selection replay", function()
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "one", "", "three" })
        local parent = vim.api.nvim_get_current_buf()
        local function visual_marks()
            local found = {}
            local virtual = {}
            for _, mark in
                ipairs(
                    vim.api.nvim_buf_get_extmarks(
                        parent,
                        -1,
                        0,
                        -1,
                        { details = true }
                    )
                )
            do
                if mark[4].hl_group == "Visual" then
                    found[#found + 1] =
                        { mark[2], mark[3], mark[4].end_row, mark[4].end_col }
                elseif mark[4].virt_text then
                    virtual[#virtual + 1] = {
                        mark[2],
                        mark[3],
                        mark[4].end_row,
                        mark[4].end_col,
                        mark[4].virt_text[1][1],
                    }
                end
            end
            return found, virtual
        end
        vim.api.nvim_win_set_cursor(0, { 1, 0 })
        keys "Vj:"
        vim.wait(200, function()
            return vim.bo.filetype == "snacks_input"
        end)
        local linewise, linewise_virtual = visual_marks()
        assert.are.same(
            { { 0, 0, 0, 3 }, { 1, 0, 1, 0 } },
            linewise,
            "an empty selected line should carry a zero-width clamp mark"
        )
        assert.are.same(
            { { 1, 0, 1, 0, " " } },
            linewise_virtual,
            "an empty selected line should draw one virtual highlighted cell"
        )
        keys "<Esc><Esc>"
        vim.wait(200, function()
            return vim.bo.filetype ~= "snacks_input"
        end)
        vim.api.nvim_win_set_cursor(0, { 1, 0 })
        keys "<C-v>j:"
        vim.wait(200, function()
            return vim.bo.filetype == "snacks_input"
        end)
        local blockwise, blockwise_virtual = visual_marks()
        assert.are.same(
            { { 0, 0, 0, 1 }, { 1, 0, 1, 0 } },
            blockwise,
            "an empty line inside a block should carry a clamp mark"
        )
        assert.are.same(
            { { 1, 0, 1, 0, " " } },
            blockwise_virtual,
            "an empty line inside a block should draw a virtual highlighted cell"
        )
    end)

    it(
        "drops the range highlight once a substitute pattern is typed",
        function()
            vim.api.nvim_buf_set_lines(
                0,
                0,
                -1,
                false,
                { "local function a()", "local function b()", "local x = 1" }
            )
            local parent = vim.api.nvim_get_current_buf()
            local function has_visual()
                for _, mark in
                    ipairs(
                        vim.api.nvim_buf_get_extmarks(
                            parent,
                            -1,
                            0,
                            -1,
                            { details = true }
                        )
                    )
                do
                    if mark[4].hl_group == "Visual" then
                        return true
                    end
                end
                return false
            end
            vim.api.nvim_win_set_cursor(0, { 1, 0 })
            keys "Vj:"
            vim.wait(200, function()
                return vim.bo.filetype == "snacks_input"
            end)
            assert.is_true(
                has_visual(),
                "the range should be highlighted on open"
            )
            vim.api.nvim_buf_set_lines(
                0,
                0,
                -1,
                false,
                { "'<,'>s,local function,test" }
            )
            vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
            assert.is_false(
                has_visual(),
                "typing a substitute pattern should drop the range highlight"
            )
            vim.api.nvim_buf_set_lines(0, 0, -1, false, { "'<,'>s," })
            vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
            assert.is_true(
                has_visual(),
                "an empty pattern should bring the range highlight back"
            )
        end
    )

    it("previews ranges built from named marks", function()
        vim.api.nvim_buf_set_lines(
            0,
            0,
            -1,
            false,
            { "local a", "local b", "local c" }
        )
        local parent = vim.api.nvim_get_current_buf()
        vim.api.nvim_buf_set_mark(parent, "a", 1, 0, {})
        vim.api.nvim_buf_set_mark(parent, "b", 2, 0, {})
        cmdline.open ""
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "'a,'bs/local" })
        vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
        assert.are.same(
            { { 0, 0, 0, 5 }, { 1, 0, 1, 5 } },
            preview_marks_for(parent),
            "named marks should bound the preview range"
        )
    end)

    it("keeps the cursor visible on a long input line", function()
        local win = cmdline.open ""
        local long = string.rep("x", 150)
        vim.api.nvim_buf_set_lines(win.buf, 0, -1, false, { long })
        vim.api.nvim_win_set_cursor(win.win, { 1, 150 })
        vim.api.nvim_exec_autocmds("TextChangedI", { buffer = win.buf })
        local leftcol = vim.api.nvim_win_call(win.win, function()
            return vim.fn.winsaveview().leftcol
        end)
        local width = vim.api.nvim_win_get_width(win.win)
        assert.is_true(
            leftcol > 0 and 150 < leftcol + width,
            ("leftcol %d should keep column 150 visible in width %d"):format(
                leftcol,
                width
            )
        )
    end)

    it("previews search-pattern and bare offset ranges", function()
        vim.api.nvim_buf_set_lines(
            0,
            0,
            -1,
            false,
            { "one", "two foo", "three foo", "four" }
        )
        local parent = vim.api.nvim_get_current_buf()
        -- The / address skips a match on the current line, so pin the
        -- cursor to a line without a match first.
        vim.api.nvim_win_set_cursor(0, { 1, 0 })
        cmdline.open ""
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "/foo/,$s/foo" })
        vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
        assert.are.same(
            { { 1, 4, 1, 7 }, { 2, 6, 2, 9 } },
            preview_marks_for(parent),
            "a search address should bound the preview from its match onward"
        )

        keys "<Esc><Esc>"
        vim.wait(200, function()
            return vim.bo.filetype ~= "snacks_input"
        end)
        vim.api.nvim_win_set_cursor(0, { 2, 0 })
        cmdline.open ""
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { ".,+1s/foo" })
        vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
        assert.are.same(
            { { 1, 4, 1, 7 }, { 2, 6, 2, 9 } },
            preview_marks_for(parent),
            "a bare offset should count from the current line"
        )
    end)

    it("peeks the lines of a typed range for plain commands", function()
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "a", "b", "c", "d", "e" })
        local parent = vim.api.nvim_get_current_buf()
        local function peek_marks()
            local found = {}
            for _, mark in
                ipairs(
                    vim.api.nvim_buf_get_extmarks(
                        parent,
                        -1,
                        0,
                        -1,
                        { details = true }
                    )
                )
            do
                if mark[4].hl_group == "CmdlineRangePeek" then
                    found[#found + 1] = mark[2]
                end
            end
            return found
        end
        cmdline.open ""
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "2,4d" })
        vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
        assert.are.same(
            { 1, 2, 3 },
            peek_marks(),
            "a 2,4 range should peek lines 2 to 4"
        )
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "%y" })
        vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
        assert.are.same(
            { 0, 1, 2, 3, 4 },
            peek_marks(),
            "a percent range should peek the whole buffer"
        )
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "/c/,$print" })
        vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
        assert.are.same(
            { 2, 3, 4 },
            peek_marks(),
            "a search address should peek from its match"
        )
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "sort" })
        vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
        assert.are.same(
            {},
            peek_marks(),
            "a command without a range should not peek"
        )
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "%s/a/X/" })
        vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
        assert.are.same(
            {},
            peek_marks(),
            "the substitute preview should take over from the peek"
        )
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "2,4d" })
        vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
        keys "<Esc><Esc>"
        vim.wait(200, function()
            return vim.bo.filetype ~= "snacks_input"
        end)
        assert.are.same(
            {},
            peek_marks(),
            "closing the input should clear the peek"
        )
    end)

    it("previews a carriage return split in the replacement", function()
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "foo bar" })
        local parent = vim.api.nvim_get_current_buf()
        cmdline.open ""
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { [[%s/foo/a\rb/]] })
        vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
        local split_text
        for _, mark in
            ipairs(
                vim.api.nvim_buf_get_extmarks(
                    parent,
                    -1,
                    0,
                    -1,
                    { details = true }
                )
            )
        do
            if mark[4].virt_lines then
                split_text = mark[4].virt_lines[1][1][1]
            end
        end
        assert.are.equal(
            "b",
            split_text,
            "the part after \\r should hang below the match as a virtual line"
        )
    end)

    it("substitutes a spaced pattern over the selection", function()
        vim.api.nvim_buf_set_lines(
            0,
            0,
            -1,
            false,
            { "local function a()", "local function b()", "local x = 1" }
        )
        vim.api.nvim_win_set_cursor(0, { 1, 0 })
        keys "Vj:"
        vim.wait(200, function()
            return vim.bo.filetype == "snacks_input"
        end)
        vim.api.nvim_buf_set_lines(
            0,
            0,
            -1,
            false,
            { "'<,'>s,local function,test" }
        )
        vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
        keys "<CR>"
        vim.wait(200, function()
            return vim.api.nvim_buf_get_lines(0, 0, 1, false)[1] == "test a()"
        end)
        assert.are.same(
            { "test a()", "test b()", "local x = 1" },
            vim.api.nvim_buf_get_lines(0, 0, -1, false),
            "a pattern with a space should substitute across the selected lines"
        )
    end)

    it(
        "asks for confirmation on a chained substitute with the c flag",
        function()
            vim.api.nvim_buf_set_lines(0, 0, -1, false, { "foo bar" })
            cmdline.open ""
            vim.api.nvim_buf_set_lines(
                0,
                0,
                -1,
                false,
                { "s/foo/X/ | s/bar/Y/c" }
            )
            vim.api.nvim_feedkeys(
                vim.api.nvim_replace_termcodes("<CR>", true, false, true),
                "x",
                false
            )
            vim.wait(200, function()
                return vim.bo.filetype ~= "snacks_input"
            end)
            vim.api.nvim_feedkeys("y", "mt", false)
            vim.api.nvim_feedkeys("", "x", false)
            assert.are.same(
                { "X Y" },
                vim.api.nvim_buf_get_lines(0, 0, -1, false),
                "the chained c prompt should read a queued answer and substitute"
            )
        end
    )

    it("registers the executed command for @: repetition", function()
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "foo one", "foo two" })
        cmdline.open ""
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "%s/foo/FOO/" })
        keys "<CR>"
        vim.wait(200, function()
            return vim.api.nvim_buf_get_lines(0, 0, 1, false)[1] == "FOO one"
        end)
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "foo one", "foo two" })
        keys "@:"
        assert.are.same(
            { "FOO one", "FOO two" },
            vim.api.nvim_buf_get_lines(0, 0, -1, false),
            "@: should repeat the substitute run through the custom cmdline"
        )
    end)
end)
