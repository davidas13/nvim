-- Differential matrix: every scenario runs once through the native cmdline
-- and once through the custom cmdline, and the resulting buffer lines must
-- match. The native run is the expected value, so the rows stay data only.
local specs = require "specs"

vim.pack.add { specs["plenary.nvim"], specs["snacks.nvim"] }
require("snacks").setup { input = require "default.plugin.snacks.input" }

local cmdline = require "default.plugin.cmdline"

local function close_inputs()
    for _, win in ipairs(vim.api.nvim_list_wins()) do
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

local function native_run(sc)
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, sc.lines)
    for _, mark in ipairs(sc.marks or {}) do
        vim.api.nvim_buf_set_mark(buf, mark[1], mark[2], mark[3], {})
    end
    pcall(function()
        vim.api.nvim_buf_call(buf, function()
            vim.cmd(sc.cmd)
        end)
    end)
    local result = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    vim.api.nvim_buf_delete(buf, { force = true })
    return result
end

local function custom_run(sc)
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_win_set_buf(0, buf)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, sc.lines)
    for _, mark in ipairs(sc.marks or {}) do
        vim.api.nvim_buf_set_mark(buf, mark[1], mark[2], mark[3], {})
    end
    cmdline.open ""
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { sc.cmd })
    vim.api.nvim_feedkeys(
        vim.api.nvim_replace_termcodes("<CR>", true, false, true),
        "x",
        false
    )
    -- The confirm runs in a scheduled callback, so wait for the input to
    -- close before reading the buffer back.
    vim.wait(1000, function()
        return vim.bo.filetype ~= "snacks_input"
    end)
    vim.wait(50)
    local result = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    close_inputs()
    vim.api.nvim_buf_delete(buf, { force = true })
    return result
end

local S = function(name, lines, cmd, marks)
    return { name = name, lines = lines, cmd = cmd, marks = marks }
end

local FOUR = { "foo one", "foo two", "foo three", "foo four" }
local MIXED = { "local a", "x local b", "local c" }

local scenarios = {
    -- Basic substitute forms and flags.
    S("s-slash", FOUR, "%s/foo/baz/"),
    S("s-comma", FOUR, "%s,foo,baz,"),
    S("s-hash", FOUR, "%s#foo#baz#"),
    S("s-pipe", FOUR, [[%s\|foo\|baz\|]]),
    S("s-g", { "foo boo" }, "%s/o/0/g"),
    S("s-nog", { "foo boo" }, "%s/o/0/"),
    S("s-i", { "FOO foo" }, "%s/FOO/x/i"),
    S("s-I", { "Foo foo" }, "%s/Foo/x/I"),
    S("s-n", FOUR, "%s/foo/bar/n"),
    S("s-e", FOUR, "%s/nomatch/x/e"),
    S("s-count", { "a", "a", "a", "a", "a", "a" }, "2,3s/a/X/2"),
    S("s-space-pattern", { "foo bar", "foo baz" }, "%s/foo bar/X/"),
    S("s-empty-repl", FOUR, "%s/foo//"),
    S("s-amp-repl", { "foo one" }, "%s/foo/[&]/"),

    -- Pattern features.
    S("p-anchor-start", { "x one", "two x" }, "%s/^x/X/"),
    S("p-anchor-end", { "one x", "x two" }, "%s/x$/X/"),
    S("p-word", { "foo foobar", "xfoo foo" }, [[%s/\<foo\>/X/]]),
    S("p-backslash-b", { "foo bar", "baz" }, [[%s/foo\b/X/]]),
    S("p-zs", { "foobar foobaz" }, [[%s/foo\zsbar/X/]]),
    S("p-ze", { "foobar foobaz" }, [[%s/foo\zebar/X/]]),
    S("p-vv", { "foo bar baz" }, [[%s/\v(foo|bar)/X/g]]),
    S("p-class", { "a1 b22 c333" }, [[%s/[0-9]\+/N/g]]),
    S("p-alt", { "foo bar baz" }, [[%s/foo\|bar/X/g]]),
    S("p-group-backref", { "aa bb", "cc dd" }, [[%s/\(\w\+\) \1/X/]]),
    S("p-c", { "FOO foo" }, [[%s/\cfoo/X/g]]),
    S("p-C", { "FOO foo" }, [[%s/\Cfoo/X/g]]),
    S("p-dotstar", { "a123z a45z" }, "%s/a.*z/X/"),
    S("p-lazy", { "a123z a45z" }, [[%s/a.\{-}z/X/g]]),
    S("p-escaped-delim", { "a/b axb" }, [[%s/a\/b/X/]]),
    S("p-class-slash", { "a/b" }, "%s/[/]/X/"),
    S("p-percent-literal", { "50% done" }, "%s/%/PCT/"),
    S("p-magic-v", { "foo123" }, [[%s/\vfoo\d+/X/]]),
    S("p-nomagic", { "foo.bar" }, [[%s/\Vfoo.bar/X/]]),
    S("p-tab", { "a\tb" }, [[%s/\t/T/]]),

    -- Replacement features.
    S("r-0", { "foo one" }, [[%s/foo/[\0]/]]),
    S("r-groups", { "hello world" }, [[%s/\(\w\+\) \(\w\+\)/\2-\1/]]),
    S("r-u", { "foo bar" }, [[%s/foo/\u&/]]),
    S("r-U-E", { "foo bar" }, [[%s/foo/\U&\E!/]]),
    S("r-L", { "FOO BAR" }, [[%s/FOO/\L&/]]),
    S("r-l", { "Foo" }, [[%s/Foo/\l&/]]),
    S("r-r", { "a,b", "c,d" }, [[%s/,/\r/g]]),
    S("r-n", { "a,b" }, [[%s/,/\n/g]]),
    S("r-t", { "a,b" }, [[%s/,/\t/g]]),
    S("r-backslash", { "foo" }, [[%s/foo/a\\b/]]),
    S("r-amp-literal", { "foo" }, [[%s/foo/\&/]]),
    S("r-eq-upper", { "foo bar" }, [[%s/foo/\=toupper(submatch(0))/]]),
    S("r-eq-len", { "aa bbb" }, [[%s/\w\+/\=len(submatch(0))/g]]),
    S("r-mixed", { "hello world" }, [[%s/\(\w\)\(\w*\)/\u\1\L\2/g]]),
    S("r-dollar-group", { "foo bar" }, [[%s/\(bar\)/[\1]/]]),
    S("r-comma-delim-group", { "foo x" }, [[%s,\(foo\),<\1>,]]),
    S("r-literal-tilde", { "foo" }, [[%s/foo/\~X/]]),
    S("r-empty-g", { "foo boo" }, "%s/o//g"),
    S("r-newline-pattern", { "one", "two" }, [[%s/one\ntwo/joined/]]),

    -- Ranges.
    S("rg-number", FOUR, "2,3s/foo/X/"),
    S("rg-dollar", FOUR, "$s/foo/X/"),
    S("rg-dot", FOUR, ".,+1s/foo/X/"),
    S("rg-minus", FOUR, "-2,.s/foo/X/"),
    S("rg-percent", FOUR, "%s/foo/X/"),
    S("rg-marks", FOUR, "'a,'bs/foo/X/", { { "a", 1, 0 }, { "b", 3, 0 } }),
    S("rg-search", { "one", "two foo", "three foo" }, "/two/,$s/foo/X/"),
    S("rg-search-q", { "one", "two foo", "three foo" }, "?two?,$s/foo/X/"),
    S("rg-plus-only", FOUR, "+2s/foo/X/"),
    S("rg-dollar-offset", FOUR, "$-1,$s/foo/X/"),
    S("rg-sort", { "c", "a", "b", "d" }, "2,4sort"),
    S("rg-join", { "a", "b", "c", "d" }, "1,3join!"),
    S("rg-move", { "a", "b", "c", "d" }, "1,2move 4"),
    S("rg-copy", { "a", "b", "c" }, "1copy 3"),
    S("rg-normal", { "a", "b", "c" }, "1,2normal! A!"),
    S("rg-global", MIXED, "g/local/d"),
    S("rg-vglobal", MIXED, "v/local/d"),
    S("rg-d", FOUR, "2,3d"),
    S("rg-put", { "a", "b" }, "1put ='X'"),
    S("rg-zero-address", FOUR, "0s/foo/X/"),

    -- Chains and abbreviations.
    S("ch-bar", { "foo bar" }, "s/foo/X/ | s/bar/Y/"),
    S("ch-silent", FOUR, "silent s/foo/X/"),
    S("ch-keeppatterns", FOUR, "keeppatterns s/zzz/X/"),
    S("ch-abbrev-s", FOUR, "2,3s/./Y/"),
    S("ch-abbrev-d", FOUR, "1d"),
    S("ch-abbrev-g", MIXED, "g/local/s/local/X/"),
    S("ch-global-normal", MIXED, "g/local/normal! A;"),
    S("ch-call", { "a" }, "call append(0, 'inserted')"),
    S("ch-inline-comment", { "foo" }, [[s/foo/X/ " trailing comment]]),
    S("ch-double-bar", { "foo bar" }, "s/foo/X/ || s/bar/Y/"),

    -- Errors and edge cases.
    S("e-invalid-regex", FOUR, "%s/(/X/"),
    S("e-nomatch", FOUR, "%s/zzz/X/"),
    S("e-unknown", FOUR, "NoSuchCommand"),
    S("e-invalid-range", FOUR, "'z,'ys/foo/X/"),
    S("e-bad-flag", FOUR, "%s/foo/X/z"),
    S("e-empty-pattern-no-search", FOUR, "%s//X/"),
    S("e-cmd-args", FOUR, "s"),

    -- More pattern and replacement coverage.
    S("x-backref-pattern", { "ab ab", "cd cd" }, [[%s/\(\w\+\) \1/Y/]]),
    S("x-very-magic-plus", { "aa bb" }, [[%s/\v(\w+) (\w+)/\2 \1/]]),
    S("x-groups-nested", { "abc" }, [[%s/\(a\(b\)c\)/[\2\1]/]]),
    S("x-class-neg", { "a1 b" }, [[%s/[^0-9]/./g]]),
    S("x-multiline-split", { "x,y,z" }, [[%s/,/\r/g]]),
    S("x-multiline-join", { "a", "b", "c" }, [[1,2s/\n//]]),
    S("x-special-chars", { "a.b a*b" }, [[%s/a\.b/X/g]]),
    S("x-dollar-repl", { "foo bar" }, [[%s/bar/$/]]),
    S("x-caret-repl", { "foo bar" }, [[%s/bar/^/]]),
    S("x-space-repl", { "foo" }, "%s/foo/a b c/"),
    S("x-uppercase-E", { "foo" }, [[%s/foo/\U&/]]),
    S("x-nested-range-offset", FOUR, "2,+1s/foo/X/"),
    S("x-mark-search", FOUR, "'a/foo/s/foo/X/", { { "a", 1, 0 } }),
    S("x-semicolon-range", FOUR, "1;/foo/,+1s/foo/X/"),
    S("x-global-range", { "keep", "x drop", "keep", "x drop" }, "g/drop/-1,.d"),
    S("x-normal-append", { "a", "b", "c" }, "%normal! A?"),
    S("x-normal-join", { "a", "b", "c" }, "2,3normal! J"),
    S("x-yank-put", { "a", "b" }, "1y | $put"),
    S("x-delete-put", { "a", "b", "c" }, "2d | $put"),
}

describe("cmdline matrix against native", function()
    it("matches native behavior in every scenario", function()
        local failures = {}
        for _, sc in ipairs(scenarios) do
            local expected = native_run(sc)
            local actual = custom_run(sc)
            if not vim.deep_equal(expected, actual) then
                failures[#failures + 1] = ("%s [%s]\n  native: %s\n  custom: %s"):format(
                    sc.name,
                    sc.cmd,
                    vim.inspect(expected),
                    vim.inspect(actual)
                )
            end
        end
        assert.is_true(
            #failures == 0,
            ("%d of %d scenarios diverged from native:\n%s"):format(
                #failures,
                #scenarios,
                table.concat(failures, "\n")
            )
        )
    end)
end)
