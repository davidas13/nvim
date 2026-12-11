-- Setup ------------------------------------------------------------------- {{{
-- Routes the `:` key through Snacks.input, so the command line is a real
-- buffer with Normal, Visual and Insert mode editing. Every other cmdline
-- entry (`/`, `q:`, `@:`, mappings) keeps the native command line.
local snacks = require "snacks"

local M = {}

--- "icon" shows a glyph for the command, "ascii" always shows the colon.
--- The glyphs come from a Nerd Font, so "unicode" would be a misnomer: the
--- ASCII colon is unicode too.
M.config = {
    symbol_style = "icon",
}

-- The symbol updates on every keystroke, so resolve each icon once.
local icon_cache = {}

---@param category string
---@param name string
---@return string
local function cached_icon(category, name)
    local key = category .. ":" .. name
    if icon_cache[key] == nil then
        local ok, icons = pcall(require, "mini.icons")
        icon_cache[key] = ok and icons.get(category, name) or ":"
    end
    return icon_cache[key]
end

local symbols = {
    help = "?",
    option = "⚙",
    file = function()
        return cached_icon("file", "file")
    end,
    lua = function()
        return cached_icon("filetype", "lua")
    end,
}

local ns = vim.api.nvim_create_namespace "default.plugin.cmdline.statusline"

--- The symbol follows the completion context, so it generalizes to every
--- command that completes something: paths, options, help tags, lua.
---@param line string
---@return string
local function command_symbol(line)
    if M.config.symbol_style == "ascii" then
        return ":"
    end
    local ok, completion_type = pcall(vim.fn.getcompletiontype, line)
    local symbol = ok and symbols[completion_type]
    if type(symbol) == "function" then
        symbol = symbol()
    end
    return symbol or ":"
end

--- Replace the prompt with a symbol for the command being typed.
---@param win snacks.win
local function update_symbol(win)
    -- Snacks.win clears win.buf before the window teardown fires TextChanged,
    -- so the autocmd can run after the input is gone.
    if not win.buf or not vim.api.nvim_buf_is_valid(win.buf) then
        return
    end
    local line = vim.api.nvim_buf_get_lines(win.buf, 0, 1, false)[1] or ""
    local statuscolumn = "%#SnacksInputTitle#" .. command_symbol(line) .. " "
    -- Window updates reapply the stored opts, so keep both in sync.
    win.opts.wo.statuscolumn = statuscolumn
    if vim.api.nvim_win_is_valid(win.win) then
        vim.wo[win.win].statuscolumn = statuscolumn
    end
end

--- Show the message history in a scratch buffer that edits like any other
--- buffer, so it keeps Normal, Visual and Insert mode and can be copied or
--- trimmed. Typed `:messages` goes here instead of the message area.
function M.messages()
    local output = vim.api.nvim_exec2("messages", { output = true }).output
        or ""
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(
        buf,
        0,
        -1,
        false,
        vim.split(output, "\n", { plain = true })
    )
    vim.bo[buf].bufhidden = "wipe"
    vim.bo[buf].filetype = "messages"
    vim.cmd "botright split"
    vim.api.nvim_win_set_buf(0, buf)
    vim.api.nvim_win_set_cursor(0, { vim.api.nvim_buf_line_count(buf), 0 })
end

local scan_segment

--- Flags of a substitute command, or nil when the text is not one with a
--- closing delimiter. Only the c flag matters to the caller.
---@param text string
---@return string?
local function substitute_flags(text)
    local range, rest = text:match "^(.-)s([^%w%s].*)$"
    if not range or not range:match "^[%s%d%.,%+%-$%%'<>]*$" then
        return nil
    end
    local delim = rest:sub(1, 1)
    local body = rest:sub(2)
    local _, after_pattern = scan_segment(body, 1, delim)
    if not after_pattern then
        return nil
    end
    local _, after_replacement = scan_segment(body, after_pattern, delim)
    if not after_replacement then
        return nil
    end
    return body:sub(after_replacement)
end

local function execute(text)
    -- The Ex abbreviation :mes and friends resolve to :messages too.
    local word = text:match "^[%d,%.%+%-%s]*([%a]+)%s*$"
    local messages = "messages"
    if word and #word >= 3 and messages:sub(1, #word) == word then
        vim.fn.histadd(":", text)
        M.messages()
        return
    end
    -- Run through the native cmdline so history and @: registration match a
    -- typed command, errors included. Noremap keeps the colon from reopening
    -- this input, and x executes before the confirm returns. Commands that
    -- ask per match (the c flag) stay queued instead, so the prompt can
    -- wait for real answers in the main loop. Only the first line runs, as
    -- the native cmdline holds one line.
    local command = text:match "^[^\n]*"
    if #command < #text then
        vim.notify(
            "Command spans multiple lines, only the first line runs",
            vim.log.levels.WARN
        )
    end
    local flags = substitute_flags(command)
    local mode = flags and flags:find("c", 1, true) and "nt" or "ntx"
    vim.api.nvim_feedkeys(":" .. command .. "\r", mode, false)
end

--- Complete against the whole command line, not just the current token.
--- Snacks.input passes only the last word to getcompletion, so `lua vim.`
--- would complete `vim.` without the `lua ` context and find nothing.
---@param findstart integer
---@param base string
---@return integer|string[]
function M.complete(findstart, base)
    local line = vim.api.nvim_get_current_line()
    local before = line:sub(1, vim.api.nvim_win_get_cursor(0)[2])
    local start = before:match ".*%s()" or 1
    if findstart == 1 then
        return start - 1
    end
    local ok, results =
        pcall(vim.fn.getcompletion, before:sub(1, start - 1) .. base, "cmdline")
    if not ok then
        return {}
    end
    -- Some contexts return bare names (Lua fields), so restore the typed
    -- prefix for the popup and the insertion.
    local prefix = base:match "^(.*[%.:])$" or ""
    local items = {}
    for _, result in ipairs(results) do
        items[#items + 1] = result:sub(1, #prefix) == prefix and result
            or prefix .. result
    end
    return items
end

--- Paint the evaluated statusline of `parent` on `buf`, one extmark per
--- highlight segment so the statusline keeps its colors.
---@param buf integer
---@param parent integer
local function paint_statusline(buf, parent)
    local ok, res = pcall(
        vim.api.nvim_eval_statusline,
        vim.wo[parent].statusline,
        { winid = parent, highlights = true, maxwidth = vim.o.columns }
    )
    if not ok then
        return
    end
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { res.str })
    local highlights = res.highlights or {}
    for i, hl in ipairs(highlights) do
        local start = hl.start
        local stop = highlights[i + 1] and highlights[i + 1].start or #res.str
        local group = hl.groups and hl.groups[#hl.groups] or hl.group
        if group and stop > start then
            vim.api.nvim_buf_set_extmark(buf, ns, 0, start, {
                end_col = stop,
                hl_group = group,
            })
        end
    end
end

--- Show the statusline of `parent` on the row above the input. The global
--- statusline belongs to the focused window, and a float cannot sit below it,
--- so the statusline is mirrored instead of kept in place.
---@param parent integer
---@return integer? win
local function open_statusline(parent)
    local buf = vim.api.nvim_create_buf(false, true)
    vim.b[buf].cmdline_statusline = true
    paint_statusline(buf, parent)
    return vim.api.nvim_open_win(buf, false, {
        relative = "editor",
        row = vim.o.lines - 2,
        col = 0,
        width = vim.o.columns,
        height = 1,
        style = "minimal",
        focusable = false,
        noautocmd = true,
        zindex = 40,
    })
end

local visual_ns = vim.api.nvim_create_namespace "default.plugin.cmdline.visual"

--- Snapshot of the visual selection. The native cmdline keeps the selection
--- highlighted while the command is typed, but the input float takes the
--- focus, which ends Visual mode in the parent window, so the highlight is
--- replayed as Visual extmarks until the input closes.
---@return {buf: integer, mode: string, row1: integer, col1: integer, row2: integer, col2: integer}?
local function capture_selection()
    local mode = vim.fn.mode()
    if mode ~= "v" and mode ~= "V" and mode ~= "\22" then
        return nil
    end
    local start = vim.fn.getpos "v"
    local finish = vim.fn.getpos "."
    local row1, col1 = start[2], start[3] - 1
    local row2, col2 = finish[2], finish[3] - 1
    if row1 > row2 or (row1 == row2 and col1 > col2) then
        row1, col1, row2, col2 = row2, col2, row1, col1
    end
    return {
        buf = vim.api.nvim_get_current_buf(),
        mode = mode,
        row1 = row1,
        col1 = col1,
        row2 = row2,
        col2 = col2,
    }
end

---@param buf integer
---@param row integer
---@return integer
local function line_length(buf, row)
    local line = vim.api.nvim_buf_get_lines(buf, row - 1, row, false)[1]
    return line and #line or 0
end

--- Redraw the captured selection as Visual highlights in its own buffer.
---@param sel? {buf: integer, mode: string, row1: integer, col1: integer, row2: integer, col2: integer}
local function paint_selection(sel)
    if not sel or not vim.api.nvim_buf_is_valid(sel.buf) then
        return
    end
    if sel.mode == "V" then
        for row = sel.row1, sel.row2 do
            vim.api.nvim_buf_set_extmark(sel.buf, visual_ns, row - 1, 0, {
                end_col = line_length(sel.buf, row),
                hl_group = "Visual",
                strict = false,
            })
        end
    elseif sel.mode == "\22" then
        local col1 = math.min(sel.col1, sel.col2)
        local col2 = math.max(sel.col1, sel.col2)
        for row = sel.row1, sel.row2 do
            local length = line_length(sel.buf, row)
            if length > 0 then
                vim.api.nvim_buf_set_extmark(
                    sel.buf,
                    visual_ns,
                    row - 1,
                    math.min(col1, length - 1),
                    {
                        end_col = math.min(col2 + 1, length),
                        hl_group = "Visual",
                        strict = false,
                    }
                )
            end
        end
    else
        vim.api.nvim_buf_set_extmark(
            sel.buf,
            visual_ns,
            sel.row1 - 1,
            sel.col1,
            {
                end_row = sel.row2 - 1,
                end_col = math.min(
                    sel.col2 + 1,
                    line_length(sel.buf, sel.row2)
                ),
                hl_group = "Visual",
                strict = false,
            }
        )
    end
end

--- Drop the replayed selection highlight.
---@param sel? {buf: integer, mode: string, row1: integer, col1: integer, row2: integer, col2: integer}
local function clear_selection(sel)
    if sel and vim.api.nvim_buf_is_valid(sel.buf) then
        vim.api.nvim_buf_clear_namespace(sel.buf, visual_ns, 0, -1)
    end
end

local preview_ns =
    vim.api.nvim_create_namespace "default.plugin.cmdline.preview"

--- One range atom with an optional offset, like `.`, `$`, `3`, `'<`, or `.+2`.
---@param atom string
---@param ctx {first: integer, last: integer, current: integer, linecount: integer}
---@return integer?
local function range_atom(atom, ctx)
    local sign, offset = atom:match "([%+%-])(%d*)$"
    local base = atom:gsub("[%+%-]%d*$", "")
    local value
    if base == "." then
        value = ctx.current
    elseif base == "$" then
        value = ctx.linecount
    elseif base == "'<" then
        value = ctx.first
    elseif base == "'>" then
        value = ctx.last
    elseif base:match "^%d+$" then
        value = tonumber(base)
    else
        return nil
    end
    if sign then
        local step = offset == "" and 1 or tonumber(offset)
        value = value + (sign == "-" and -step or step)
    end
    return value
end

--- Resolve the range typed before an `s` command to first and last lines.
--- Covers %, marks, numbers, dot, and dollar forms. Anything else returns
--- nil so the preview stays silent for unrecognized commands.
---@param range string
---@param ctx {first: integer, last: integer, current: integer, linecount: integer}
---@return integer?, integer?
local function resolve_range(range, ctx)
    local text = range:gsub("%s+", "")
    if text == "" then
        return ctx.current, ctx.current
    elseif text == "%" then
        return 1, ctx.linecount
    elseif text == "'<,'>" then
        return ctx.first, ctx.last
    end
    local left, right = text:match "^([^,]+),([^,]+)$"
    local first = range_atom(left or text, ctx)
    local last = range_atom(right or text, ctx)
    if not first or not last then
        return nil, nil
    end
    if first > last then
        first, last = last, first
    end
    return math.max(first, 1), math.min(last, ctx.linecount)
end

--- Scan one delimiter-separated segment of a substitute command. An escaped
--- delimiter joins the segment as a literal character.
---@param body string
---@param start integer
---@param delim string
---@return string, integer?
scan_segment = function(body, start, delim)
    local chars = {}
    local i = start
    while i <= #body do
        local char = body:sub(i, i)
        if char == "\\" and body:sub(i + 1, i + 1) == delim then
            chars[#chars + 1] = delim
            i = i + 2
        elseif char == delim then
            return table.concat(chars), i + 1
        else
            chars[#chars + 1] = char
            i = i + 1
        end
    end
    return table.concat(chars), nil
end

--- Expand whole-match references in a replacement. Escapes the preview does
--- not expand (capture groups, case folds, \r) return nil so the caller can
--- fall back to highlighting the pattern instead of showing wrong text.
---@param replacement string
---@param matched string
---@return string?
local function expand_replacement(replacement, matched)
    local out = {}
    local i = 1
    while i <= #replacement do
        local char = replacement:sub(i, i)
        if char == "&" then
            out[#out + 1] = matched
            i = i + 1
        elseif char == "\\" then
            local next_char = replacement:sub(i + 1, i + 1)
            if next_char == "0" then
                out[#out + 1] = matched
            elseif next_char == "&" then
                out[#out + 1] = "&"
            elseif next_char == "" then
                out[#out + 1] = "\\"
            else
                return nil
            end
            i = i + 2
        else
            out[#out + 1] = char
            i = i + 1
        end
    end
    return table.concat(out)
end

--- Paint the native inccommand preview for a substitute command. While the
--- pattern is typed, every match is highlighted. Once the replacement
--- starts, the matches that would change show the replacement text instead,
--- first match per line unless the g flag is present. The delimiter is free,
--- comma included.
---@param text string
---@param ctx {buf: integer, first: integer, last: integer, current: integer, linecount: integer}
local function update_preview(text, ctx)
    if not vim.api.nvim_buf_is_valid(ctx.buf) then
        return
    end
    vim.api.nvim_buf_clear_namespace(ctx.buf, preview_ns, 0, -1)
    local range, rest = text:match "^(.-)s([^%w%s].*)$"
    if not range then
        return
    end
    local first, last = resolve_range(range, ctx)
    if not first then
        return
    end
    local delim = rest:sub(1, 1)
    local body = rest:sub(2)
    local pattern, after_pattern = scan_segment(body, 1, delim)
    local replacement, flags
    if after_pattern then
        local after_replacement
        replacement, after_replacement =
            scan_segment(body, after_pattern, delim)
        flags = after_replacement and body:sub(after_replacement) or ""
    end
    if pattern == "" then
        return
    end
    local ok, regex = pcall(vim.regex, pattern)
    if not ok then
        return
    end
    local preview_replacement = replacement ~= nil
        and expand_replacement(replacement, "") ~= nil
    -- Concealing needs conceallevel, which is 0 by default, so hide the
    -- matched text with a group whose foreground matches the IncSearch
    -- background instead. Redefined per paint so colorscheme changes apply.
    local hide_group
    if preview_replacement then
        local incsearch =
            vim.api.nvim_get_hl(0, { name = "IncSearch", link = false })
        if incsearch.bg then
            vim.api.nvim_set_hl(
                0,
                "CmdlineSubstitutePreview",
                { fg = incsearch.bg, bg = incsearch.bg }
            )
            hide_group = "CmdlineSubstitutePreview"
        end
    end
    for row = first, last do
        local line = vim.api.nvim_buf_get_lines(ctx.buf, row - 1, row, false)[1]
            or ""
        local matches = {}
        -- match_str takes no init offset and reports indices inside the
        -- string it receives, so scan the remainder and shift by pos.
        local pos = 0
        while pos <= #line do
            local start, finish = regex:match_str(line:sub(pos + 1))
            if not start then
                break
            end
            start = start + pos
            finish = finish + pos
            if finish == start then
                finish = start + 1
            end
            matches[#matches + 1] = { start, finish }
            pos = finish
        end
        for index, match in ipairs(matches) do
            -- Above the selection replay priority, or the Visual marks
            -- painted first would swallow the match highlight.
            local opts = {
                end_col = match[2],
                hl_group = "IncSearch",
                priority = 5000,
                strict = false,
            }
            if preview_replacement then
                if flags:find "g" or index == 1 then
                    local matched = line:sub(match[1] + 1, match[2])
                    local expanded = expand_replacement(replacement, matched)
                    -- Hide the matched text and overlay the replacement.
                    -- virt_text_replace is not an extmark option, so the
                    -- preview pairs a hiding mark with an overlay mark.
                    local hide_opts = {
                        end_col = match[2],
                        priority = 5000,
                        strict = false,
                    }
                    if hide_group then
                        hide_opts.hl_group = hide_group
                    else
                        hide_opts.conceal = ""
                        hide_opts.hl_group = "IncSearch"
                    end
                    vim.api.nvim_buf_set_extmark(
                        ctx.buf,
                        preview_ns,
                        row - 1,
                        match[1],
                        hide_opts
                    )
                    if expanded ~= "" then
                        vim.api.nvim_buf_set_extmark(
                            ctx.buf,
                            preview_ns,
                            row - 1,
                            match[1],
                            {
                                end_col = match[2],
                                priority = 5000,
                                strict = false,
                                virt_text = { { expanded, "IncSearch" } },
                                virt_text_pos = "overlay",
                            }
                        )
                    end
                    opts = nil
                else
                    opts = nil
                end
            end
            if opts then
                vim.api.nvim_buf_set_extmark(
                    ctx.buf,
                    preview_ns,
                    row - 1,
                    match[1],
                    opts
                )
            end
        end
    end
end

local function clear_preview(buf)
    if vim.api.nvim_buf_is_valid(buf) then
        vim.api.nvim_buf_clear_namespace(buf, preview_ns, 0, -1)
    end
end

--- Open the command line input, prefilled with an optional Ex range.
---@param prefix? string
---@return snacks.win?
function M.open(prefix)
    prefix = prefix or ""
    if vim.bo.filetype == "snacks_input" then
        return
    end
    local parent = vim.api.nvim_get_current_win()
    -- Capture while the keymap still runs in Visual mode; entering the input
    -- float ends it.
    local selection = capture_selection()
    local parent_buf = vim.api.nvim_get_current_buf()
    local parent_line = vim.api.nvim_win_get_cursor(parent)[1]
    -- The statusline takes the last row while cmdheight is 1. Dropping it to 0
    -- frees the two bottom rows for the mirrored statusline and the input,
    -- stacked in the same order as the native cmdline.
    local cmdheight = vim.o.cmdheight
    vim.o.cmdheight = 0
    local statusline = open_statusline(parent)
    local win = snacks.input({
        prompt = "",
        default = prefix,
        win = {
            keys = {
                c_ctrl_c = { "<c-c>", "cancel", mode = { "i", "n" } },
            },
            on_close = function()
                clear_selection(selection)
                clear_preview(parent_buf)
                vim.o.cmdheight = cmdheight
                if statusline and vim.api.nvim_win_is_valid(statusline) then
                    pcall(vim.api.nvim_win_close, statusline, true)
                end
            end,
        },
    }, function(text)
        if text and text ~= "" then
            execute(text)
        end
    end)
    -- Snacks.input sets its own omnifunc and M.resolve gives its defaults the
    -- last word, so the override goes into the stored opts as well, or window
    -- updates would bring the old one back.
    local complete = "v:lua.require'default.plugin.cmdline'.complete"
    win.opts.bo.omnifunc = complete
    win.opts.bo.completefunc = complete
    vim.bo[win.buf].omnifunc = complete
    vim.bo[win.buf].completefunc = complete
    paint_selection(selection)
    local function refresh_preview()
        if not win.buf or not vim.api.nvim_buf_is_valid(win.buf) then
            return
        end
        local text = vim.api.nvim_buf_get_lines(win.buf, 0, 1, false)[1] or ""
        update_preview(text, {
            buf = parent_buf,
            first = selection and selection.row1 or parent_line,
            last = selection and selection.row2 or parent_line,
            current = parent_line,
            linecount = vim.api.nvim_buf_line_count(parent_buf),
        })
    end
    refresh_preview()
    update_symbol(win)
    vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
        buffer = win.buf,
        callback = function()
            update_symbol(win)
            refresh_preview()
        end,
    })
    -- Navigate the native : history, so entries are shared with q:, @: and
    -- across sessions. Up and Down search by the current line as a prefix,
    -- like the native cmdline. PageUp and PageDown step without searching.
    -- Edited lines are kept per position, so stepping away and back does
    -- not lose them.
    local position = 0
    local saved = {}
    local function recall(text)
        vim.api.nvim_buf_set_lines(win.buf, 0, -1, false, { text })
        vim.api.nvim_win_set_cursor(win.win, { 1, #text })
        update_symbol(win)
    end
    local function step(delta, plain)
        if not win.win or not vim.api.nvim_win_is_valid(win.win) then
            return
        end
        saved[position] = vim.api.nvim_get_current_line()
        local prefix = plain and "" or saved[position]
        local index = position + delta
        while index <= -1 do
            local entry = vim.fn.histget(":", index)
            if entry == "" then
                break
            end
            if prefix == "" or entry:sub(1, #prefix) == prefix then
                position = index
                recall(saved[position] or entry)
                return
            end
            index = index + delta
        end
        if delta > 0 and position < 0 then
            position = 0
            recall(saved[0] or "")
        end
    end
    vim.keymap.set({ "i", "n" }, "<Up>", function()
        step(-1)
    end, { buffer = win.buf, silent = true })
    vim.keymap.set({ "i", "n" }, "<Down>", function()
        step(1)
    end, { buffer = win.buf, silent = true })
    vim.keymap.set({ "i", "n" }, "<PageUp>", function()
        step(-1, true)
    end, { buffer = win.buf, silent = true })
    vim.keymap.set({ "i", "n" }, "<PageDown>", function()
        step(1, true)
    end, { buffer = win.buf, silent = true })
    -- Cmdline cursor keys. In Insert mode these keys insert text there, so
    -- the prompt buffer needs the cmdline meaning mapped explicitly.
    local function move_cursor(to_end)
        if not win.win or not vim.api.nvim_win_is_valid(win.win) then
            return
        end
        local line = vim.api.nvim_get_current_line()
        vim.api.nvim_win_set_cursor(win.win, { 1, to_end and #line or 0 })
    end
    vim.keymap.set({ "i", "n" }, "<C-b>", function()
        move_cursor(false)
    end, { buffer = win.buf, silent = true })
    vim.keymap.set({ "i", "n" }, "<C-a>", function()
        move_cursor(false)
    end, { buffer = win.buf, silent = true })
    vim.keymap.set({ "i", "n" }, "<C-e>", function()
        move_cursor(true)
    end, { buffer = win.buf, silent = true })
    -- One Esc cancels from Insert too, like the native cmdline. An open
    -- completion popup takes the first Esc instead.
    vim.keymap.set("i", "<Esc>", function()
        if vim.fn.pumvisible() == 1 then
            win:execute "cmp_close"
        else
            win:execute "cancel"
        end
    end, { buffer = win.buf, silent = true })
    return win
end

vim.keymap.set("n", ":", function()
    local count = vim.v.count
    local prefix = count > 1 and (".,.+" .. (count - 1))
        or count == 1 and "."
        or ""
    M.open(prefix)
end, { desc = "Command line", silent = true })

-- The marks prefill matches the native cmdline, so a recalled substitute
-- reapplies to the current selection instead of the typed line numbers.
vim.keymap.set("x", ":", function()
    M.open "'<,'>"
end, { desc = "Command line range", silent = true })
-- }}}
return M
