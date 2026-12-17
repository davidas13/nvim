-- Setup ------------------------------------------------------------------- {{{
-- Routes the `:` key through Snacks.input, so the command line is a real
-- buffer with Normal, Visual and Insert mode editing. Every other cmdline
-- entry (`/`, `q:`, `@:`, mappings) keeps the native command line.
-- Limits versus a native cmdline, by construction: cnoremap, cabbrev, and
-- <C-\>e mappings cannot run while typing because getcmdline() is empty in
-- a prompt buffer, Tab opens the completion popup where a second Tab or
-- C-n accepts (C-l, C-d, and C-a keep their cmdline meanings), and answers
-- queued ahead for a nested input() prompt can reorder around the
-- scheduled replay. Interactive typing is unaffected by the last one.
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
local last_replacement = ""

--- Flags and replacement of a substitute command, or nil when the text is
--- not one with a closing delimiter.
---@param text string
---@return string?, string?
local function substitute_flags(text)
    local range, rest = text:match "^(.-)s([^%w%s].*)$"
    if not range or not range:match "^[%s%d%.,%+%-$%%'<>]*$" then
        return nil, nil
    end
    local delim = rest:sub(1, 1)
    local body = rest:sub(2)
    local _, after_pattern = scan_segment(body, 1, delim)
    if not after_pattern then
        return nil, nil
    end
    local replacement, after_replacement =
        scan_segment(body, after_pattern, delim)
    if not after_replacement then
        return nil, nil
    end
    -- Only the token right after the delimiter holds flags. A trailing
    -- comment or a chained command must not contribute letters like the c
    -- in "comment", which would switch execution into the queued mode.
    return body:sub(after_replacement):match "^([%a]*%d*)", replacement
end

-- Native cmdlines also update the previous replacement used by tilde.
-- CmdlineLeave still exposes the departed line through getcmdline.
vim.api.nvim_create_autocmd("CmdlineLeave", {
    callback = function()
        -- Only Ex cmdlines can hold a substitute. A search line that looks
        -- like one, such as /s/a/b/, must not update the tilde replacement.
        if vim.fn.getcmdtype() ~= ":" then
            return
        end
        local _, replacement = substitute_flags(vim.fn.getcmdline())
        if replacement ~= nil then
            last_replacement = replacement
        end
    end,
})

--- True when any substitute in the line carries the c flag, chained ones
--- included. The c prompt reads answers from the typeahead, which only works
--- when the command is queued instead of executed synchronously.
---@param text string
---@return boolean
local function needs_confirmation(text)
    local init = 1
    while true do
        local s, e, delim = text:find("s([^%w%s])", init)
        if not s then
            return false
        end
        local body = text:sub(e + 1)
        local _, after_pattern = scan_segment(body, 1, delim)
        local after_replacement
        if after_pattern then
            -- Separate from the call, since `x and f()` keeps one value.
            _, after_replacement = scan_segment(body, after_pattern, delim)
        end
        if after_replacement then
            local flags = body:sub(after_replacement):match "^([%a]*%d*)"
            if flags:find("c", 1, true) then
                return true
            end
            init = e + after_replacement
        else
            init = e + 1
        end
    end
end

local function execute(text)
    -- A multiline paste or register insertion holds several commands at
    -- once. Refuse instead of executing whichever fragment is first.
    if text:find("\n", 1, true) then
        vim.notify(
            "Refusing to execute a multiline command from the prompt",
            vim.log.levels.WARN
        )
        return
    end
    -- The Ex abbreviation :mes and friends resolve to :messages too, with
    -- an optional range, a silent prefix, a trailing comment, or a bar
    -- suffix that runs after the message buffer opens.
    local body = text:match "^[%d%.,%+%-$%%'<>%s]*(.+)$"
    local stripped = body
        and (body:match "^silent%s+(.+)$" or body:match "^sil%s+(.+)$" or body)
    local word, remainder
    if stripped then
        word, remainder = stripped:match "^([%a]+)(.*)$"
    end
    local messages = "messages"
    if word and #word >= 3 and messages:sub(1, #word) == word then
        remainder = remainder or ""
        if remainder:match "^%s*$" or remainder:match "^%s*\"" then
            vim.fn.histadd(":", text)
            M.messages()
            return
        end
        local suffix = remainder:match "^%s*|%s*(.+)$"
        if suffix then
            vim.fn.histadd(":", text)
            M.messages()
            execute(suffix)
            return
        end
    end
    -- Run through the native cmdline so history and @: registration match a
    -- typed command, errors included. Noremap keeps the colon from reopening
    -- this input, and x executes before the confirm returns. Commands that
    -- ask per match (the c flag) stay queued instead, so the prompt can
    -- wait for real answers in the main loop.
    local command = text
    local _, replacement = substitute_flags(command)
    if replacement ~= nil then
        last_replacement = replacement
    end
    local mode = needs_confirmation(command) and "nt" or "ntx"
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

--- Draw the virtual cells of a selection segment that run past the end of
--- its line. Extmark ranges clamp to the line text, so the cells beyond it
--- are drawn as inline virtual spaces instead.
---@param buf integer
---@param row integer
---@param col integer
---@param count integer
local function paint_virtual(buf, row, col, count)
    if count <= 0 then
        return
    end
    vim.api.nvim_buf_set_extmark(buf, visual_ns, row - 1, col, {
        end_col = col,
        priority = 4096,
        strict = false,
        virt_text = { { string.rep(" ", count), "Visual" } },
        virt_text_pos = "inline",
    })
end

--- Redraw the captured selection as Visual highlights in its own buffer.
---@param sel? {buf: integer, mode: string, row1: integer, col1: integer, row2: integer, col2: integer}
local function paint_selection(sel)
    if not sel or not vim.api.nvim_buf_is_valid(sel.buf) then
        return
    end
    if sel.mode == "V" then
        for row = sel.row1, sel.row2 do
            local length = line_length(sel.buf, row)
            vim.api.nvim_buf_set_extmark(sel.buf, visual_ns, row - 1, 0, {
                end_col = math.max(length, 1),
                hl_group = "Visual",
                strict = false,
            })
            -- An empty line still gets one highlighted cell, like native.
            paint_virtual(sel.buf, row, length, math.max(1 - length, 0))
        end
    elseif sel.mode == "\22" then
        local col1 = math.min(sel.col1, sel.col2)
        local col2 = math.max(sel.col1, sel.col2)
        for row = sel.row1, sel.row2 do
            local length = line_length(sel.buf, row)
            -- Unclamped on purpose. The mark extends over virtual cells
            -- past short lines, like the native block highlight.
            vim.api.nvim_buf_set_extmark(sel.buf, visual_ns, row - 1, col1, {
                end_col = col2 + 1,
                hl_group = "Visual",
                strict = false,
            })
            paint_virtual(
                sel.buf,
                row,
                math.min(col1, length),
                math.max(col2 + 1 - math.max(col1, length), 0)
            )
        end
    else
        local last_length = line_length(sel.buf, sel.row2)
        vim.api.nvim_buf_set_extmark(
            sel.buf,
            visual_ns,
            sel.row1 - 1,
            sel.col1,
            {
                end_row = sel.row2 - 1,
                end_col = last_length == 0 and 1
                    or math.min(sel.col2 + 1, last_length),
                hl_group = "Visual",
                strict = false,
            }
        )
        if last_length == 0 then
            paint_virtual(sel.buf, sel.row2, 0, 1)
        end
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

local effective_pattern

--- One range atom with an optional offset, like `.`, `$`, `3`, `'<`, or `.+2`.
---@param atom string
---@param ctx {first: integer, last: integer, current: integer, linecount: integer}
---@return integer?
local function range_atom(atom, ctx)
    atom = atom:match "^%s*(.-)%s*$"
    local sign, offset = atom:match "([%+%-])(%d*)$"
    local base = atom:gsub("[%+%-]%d*$", "")
    local value
    if base == "." or (base == "" and sign) then
        value = ctx.current
    elseif base == "$" then
        value = ctx.linecount
    elseif base == "'<" then
        value = ctx.first
    elseif base == "'>" then
        value = ctx.last
    elseif base:match "^'[%a']$" then
        -- Marks live per buffer, and this runs in the input buffer context.
        local mark_line = vim.api.nvim_buf_call(ctx.buf, function()
            return vim.fn.getpos(base)[2]
        end)
        if mark_line == 0 then
            return nil
        end
        value = mark_line
    elseif base:match "^%d+$" then
        value = tonumber(base)
    elseif base:sub(1, 1) == "/" or base:sub(1, 1) == "?" then
        -- Search-pattern address. Like :h :/* the match on the current
        -- line is skipped, so the scan starts one line away and wraps.
        local delim = base:sub(1, 1)
        if base:sub(-1) ~= delim or #base < 2 then
            return nil
        end
        local wanted = effective_pattern(
            base:sub(2, -2):gsub("\\" .. delim, delim),
            "",
            delim
        )
        local found
        local order = {}
        if delim == "/" then
            for row = ctx.current + 1, ctx.linecount do
                order[#order + 1] = row
            end
            for row = 1, ctx.current do
                order[#order + 1] = row
            end
        else
            for row = ctx.current - 1, 1, -1 do
                order[#order + 1] = row
            end
            for row = ctx.linecount, ctx.current, -1 do
                order[#order + 1] = row
            end
        end
        for _, row in ipairs(order) do
            local line = vim.api.nvim_buf_get_lines(
                ctx.buf,
                row - 1,
                row,
                false
            )[1] or ""
            local ok_match, at = pcall(vim.fn.match, line, wanted)
            if ok_match and at ~= -1 then
                found = row
                break
            end
        end
        if not found then
            return nil
        end
        value = found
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
    -- Trim only. Spaces inside a /pat/ address are part of the pattern.
    local text = range:match "^%s*(.-)%s*$"
    if text == "" then
        return ctx.current, ctx.current
    elseif text == "%" then
        return 1, ctx.linecount
    elseif text == "'<,'>" then
        return ctx.first, ctx.last
    end
    -- Split on the comma that is not inside a /pat/ or ?pat? address.
    local left, right
    local search_delim
    local i = 1
    while i <= #text do
        local char = text:sub(i, i)
        if char == "\\" then
            i = i + 2
        elseif search_delim then
            if char == search_delim then
                search_delim = nil
            end
            i = i + 1
        elseif char == "/" or char == "?" then
            search_delim = char
            i = i + 1
        elseif char == "," then
            left = text:sub(1, i - 1)
            right = text:sub(i + 1)
            break
        else
            i = i + 1
        end
    end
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
    local class_start
    while i <= #body do
        local char = body:sub(i, i)
        local next_char = body:sub(i + 1, i + 1)
        if char == "\\" and next_char == "\\" then
            chars[#chars + 1] = "\\\\"
            i = i + 2
        elseif char == "\\" and next_char == delim then
            chars[#chars + 1] = delim
            i = i + 2
        elseif class_start then
            chars[#chars + 1] = char
            -- A ] right after [ or [^ is a literal member, not the close.
            local first_member = i == class_start + 1
                or (
                    i == class_start + 2
                    and body:sub(class_start + 1, class_start + 1) == "^"
                )
            if char == "]" and not first_member then
                class_start = nil
            end
            i = i + 1
        elseif char == "[" then
            class_start = i
            chars[#chars + 1] = char
            i = i + 1
        elseif char == delim then
            return table.concat(chars), i + 1
        else
            chars[#chars + 1] = char
            i = i + 1
        end
    end
    return table.concat(chars), nil
end

--- The pattern that actually runs, with case sensitivity resolved. An
--- explicit \c or \C in the pattern wins. Otherwise the i and I flags win,
--- then ignorecase and smartcase. A delimiter the scanner unescaped is
--- re-escaped when it would be a regex metacharacter.
---@param pattern string
---@param flags string
---@param delim string
---@return string
effective_pattern = function(pattern, flags, delim)
    local pat = pattern
    if delim:match "[%.%[%]%(%)%*%+%-%?%^%$%|%~%#]" then
        local out = {}
        for i = 1, #pat do
            local char = pat:sub(i, i)
            out[#out + 1] = char == delim and ("\\" .. delim) or char
        end
        pat = table.concat(out)
    end
    if pat:find "\\[cC]" then
        return pat
    end
    local sensitive = true
    if flags:find("i", 1, true) then
        sensitive = false
    elseif not flags:find("I", 1, true) and vim.o.ignorecase then
        sensitive = vim.o.smartcase and pat:find "%u" ~= nil or false
    end
    return (sensitive and "\\C" or "\\c") .. pat
end

--- Expand references in a replacement: &, \0, \1 to \9, ~ for the previous
--- replacement, \t, \\, and the case folds \u \l \U \L \E. Escapes the
--- preview does not expand (\r, \n, \=) return nil so the caller can fall
--- back to highlighting the pattern instead of showing wrong text.
---@param replacement string
---@param matched string
---@param groups string[]
---@return string?
local function expand_replacement(replacement, matched, groups)
    local out = {}
    local fold_mode
    local fold_first
    local function push(text)
        if text == "" then
            return
        end
        if fold_mode or fold_first then
            local first = text:sub(1, 1)
            local rest = text:sub(2)
            if
                fold_first == "upper"
                or (not fold_first and fold_mode == "upper")
            then
                first = first:upper()
            elseif
                fold_first == "lower"
                or (not fold_first and fold_mode == "lower")
            then
                first = first:lower()
            end
            if fold_mode == "upper" then
                rest = rest:upper()
            elseif fold_mode == "lower" then
                rest = rest:lower()
            end
            fold_first = nil
            out[#out + 1] = first .. rest
        else
            out[#out + 1] = text
        end
    end
    local i = 1
    while i <= #replacement do
        local char = replacement:sub(i, i)
        if char == "&" then
            push(matched)
            i = i + 1
        elseif char == "~" then
            push(last_replacement)
            i = i + 1
        elseif char == "\\" then
            local next_char = replacement:sub(i + 1, i + 1)
            if next_char == "0" then
                push(matched)
            elseif next_char:match "^[1-9]$" then
                -- groups follows matchlist layout, whole match at index 1.
                push(groups[tonumber(next_char) + 1] or "")
            elseif next_char == "&" then
                push "&"
            elseif next_char == "\\" then
                push "\\"
            elseif next_char == "t" then
                push "\t"
            elseif next_char == "r" then
                push "\n"
            elseif next_char == "u" then
                fold_first = "upper"
            elseif next_char == "l" then
                fold_first = "lower"
            elseif next_char == "U" then
                fold_mode = "upper"
            elseif next_char == "L" then
                fold_mode = "lower"
            elseif next_char == "E" then
                fold_mode = nil
            elseif next_char == "" then
                push "\\"
            else
                return nil
            end
            i = i + 2
        else
            push(char)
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
    local pattern, replacement, flags, delim
    if rest then
        delim = rest:sub(1, 1)
        local body = rest:sub(2)
        local after_pattern
        pattern, after_pattern = scan_segment(body, 1, delim)
        if after_pattern then
            local after_replacement
            replacement, after_replacement =
                scan_segment(body, after_pattern, delim)
            flags = after_replacement and body:sub(after_replacement) or ""
        end
    else
        -- Repeat forms reuse the last substitute: :s with only flags, and :&
        local repeat_range, repeat_flags = text:match "^(.-)s([%a%d]*)$"
        if not repeat_range then
            repeat_range, repeat_flags = text:match "^(.-)&([%a%d]*)$"
        end
        if not repeat_range then
            return
        end
        range = repeat_range
        flags = repeat_flags
        pattern = vim.fn.getreg "/"
        replacement = last_replacement
        delim = "/"
    end
    local first, last = resolve_range(range, ctx)
    if not first then
        return
    end
    if pattern == "" then
        pattern = vim.fn.getreg "/"
    end
    if pattern == "" then
        return
    end
    flags = flags or ""
    local flag_letters, flag_count_text = flags:match "^([%a]*)(%d*)"
    local flag_count = tonumber(flag_count_text) or 0
    if flag_count > 0 then
        -- A count after the flags substitutes that many lines starting at
        -- the last line of the range.
        first, last = last, math.min(ctx.linecount, last + flag_count - 1)
    end
    local effective = effective_pattern(pattern, flag_letters, delim)
    local ok = pcall(vim.regex, effective)
    if not ok then
        return
    end
    local global = flag_letters:find("g", 1, true) ~= nil
    if vim.o.gdefault then
        global = not global
    end
    local preview_replacement = replacement ~= nil
        and not flag_letters:find("n", 1, true)
        and expand_replacement(replacement, "", {}) ~= nil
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
        -- match() with a start offset treats that offset as the line start
        -- for ^, so later matches search through a wrapped pattern that
        -- consumes the real prefix first. Patterns with backreferences
        -- keep the plain search, since the wrapper would renumber them.
        local has_backref = effective:find "\\[1-9]" ~= nil
        local pos = 0
        while pos <= #line do
            local search = effective
            local search_pos = pos
            if pos > 0 and not has_backref then
                search = "^.\\{"
                    .. pos
                    .. "}\\zs.\\{-}\\zs\\("
                    .. effective
                    .. "\\)"
                search_pos = 0
            end
            local ok_match, start =
                pcall(vim.fn.match, line, search, search_pos)
            if not ok_match or start == -1 then
                break
            end
            local ml = vim.fn.matchlist(line, effective, start)
            local finish = start + #(ml[1] or "")
            matches[#matches + 1] = { start, finish, ml }
            pos = finish == start and start + 1 or finish
        end
        for index, match in ipairs(matches) do
            -- Above the selection replay priority, or the Visual marks
            -- painted first would swallow the match highlight.
            local opts = {
                end_col = match[2] == match[1]
                        and math.min(match[1] + 1, #line)
                    or match[2],
                hl_group = "IncSearch",
                priority = 5000,
                strict = false,
            }
            if preview_replacement then
                if global or index == 1 then
                    local matched = line:sub(match[1] + 1, match[2])
                    local expanded =
                        expand_replacement(replacement, matched, match[3])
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
                    -- A \r in the replacement splits the line. The first
                    -- segment overlays the match, the rest hang below it
                    -- as virtual lines, like the native preview.
                    local segments = {}
                    for segment in (expanded .. "\n"):gmatch "(.-)\n" do
                        segments[#segments + 1] = segment
                    end
                    if #segments > 1 then
                        local virt_lines = {}
                        for s = 2, #segments do
                            virt_lines[#virt_lines + 1] =
                                { { segments[s], "IncSearch" } }
                        end
                        hide_opts.virt_lines = virt_lines
                    end
                    vim.api.nvim_buf_set_extmark(
                        ctx.buf,
                        preview_ns,
                        row - 1,
                        match[1],
                        hide_opts
                    )
                    if segments[1] ~= "" then
                        local expanded = segments[1]
                        -- Overlay draws over the match without shifting the
                        -- text after it, so only the part that fits goes
                        -- there. The overflow is inserted inline at the match
                        -- end, which shifts the following text right like
                        -- the native preview.
                        local match_length = match[2] - match[1]
                        local head = expanded:sub(1, match_length)
                        local tail = expanded:sub(match_length + 1)
                        if head ~= "" then
                            vim.api.nvim_buf_set_extmark(
                                ctx.buf,
                                preview_ns,
                                row - 1,
                                match[1],
                                {
                                    end_col = match[2],
                                    priority = 5000,
                                    strict = false,
                                    virt_text = { { head, "IncSearch" } },
                                    virt_text_pos = "overlay",
                                }
                            )
                        end
                        if tail ~= "" then
                            vim.api.nvim_buf_set_extmark(
                                ctx.buf,
                                preview_ns,
                                row - 1,
                                match[2],
                                {
                                    end_col = match[2],
                                    priority = 5000,
                                    strict = false,
                                    virt_text = { { tail, "IncSearch" } },
                                    virt_text_pos = "inline",
                                }
                            )
                        end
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

local peek_ns = vim.api.nvim_create_namespace "default.plugin.cmdline.peek"
vim.api.nvim_set_hl(0, "CmdlineRangePeek", { link = "Visual", default = true })

local function clear_peek(buf)
    if vim.api.nvim_buf_is_valid(buf) then
        vim.api.nvim_buf_clear_namespace(buf, peek_ns, 0, -1)
    end
end

--- Highlight the lines a typed Ex range covers, for commands without their
--- own preview. The selection replay already shows the marks range, so a
--- range equal to it is skipped. nvim_parse_cmd resolves numbers, $,
--- search addresses, and offsets, but fails on unset marks while the
--- input is open, which falls back to the captured selection.
---@param text string
---@param buf integer
---@param selection? {row1: integer, row2: integer}
local function update_range_peek(text, buf, selection)
    if not vim.api.nvim_buf_is_valid(buf) then
        return
    end
    vim.api.nvim_buf_clear_namespace(buf, peek_ns, 0, -1)
    -- Parse in a parent window, or % and $ resolve against the one-line
    -- prompt buffer and . resolves against the prompt cursor.
    local ok, parsed = true, nil
    local function parse()
        ok, parsed = pcall(vim.api.nvim_parse_cmd, text, {})
    end
    local parent_win = vim.fn.win_findbuf(buf)[1]
    if parent_win then
        vim.api.nvim_win_call(parent_win, parse)
    else
        parse()
    end
    local first, last
    if ok and parsed.range then
        first, last = parsed.range[1], parsed.range[2]
    elseif selection and text:match "^%s*'<,'>" then
        first, last = selection.row1, selection.row2
    else
        return
    end
    if selection and first == selection.row1 and last == selection.row2 then
        return
    end
    local linecount = vim.api.nvim_buf_line_count(buf)
    first, last = math.max(first, 1), math.min(last, linecount)
    if first > last then
        return
    end
    for row = first, last do
        local length = #(
            vim.api.nvim_buf_get_lines(buf, row - 1, row, false)[1] or ""
        )
        vim.api.nvim_buf_set_extmark(buf, peek_ns, row - 1, 0, {
            end_col = math.max(length, 1),
            hl_group = "CmdlineRangePeek",
            priority = 4000,
            strict = false,
        })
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
    -- Capture while the keymap still runs in Visual mode. Entering the input
    -- float ends it.
    local selection = capture_selection()
    local parent_buf = vim.api.nvim_get_current_buf()
    local parent_line = vim.api.nvim_win_get_cursor(parent)[1]
    -- Register insertion in the prompt reads the prompt buffer, so capture
    -- the parent objects (% # word file line) while the parent is current.
    local parent_context = {
        percent = vim.fn.expand "%",
        alternate = vim.fn.expand "#",
        cword = vim.fn.expand "<cword>",
        cWORD = vim.fn.expand "<cWORD>",
        cfile = vim.fn.expand "<cfile>",
        cline = vim.fn.getline ".",
    }
    local found_file = parent_context.cfile ~= ""
            and vim.fn.findfile(parent_context.cfile)
        or ""
    parent_context.cfile_path = found_file ~= "" and found_file
        or parent_context.cfile
    -- The statusline takes the last row while cmdheight is 1. Dropping it to 0
    -- frees the two bottom rows for the mirrored statusline and the input,
    -- stacked in the same order as the native cmdline.
    local cmdheight = vim.o.cmdheight
    vim.o.cmdheight = 0
    local statusline = open_statusline(parent)
    -- Closing a window is blocked while the input closes (E565), and a
    -- swallowed failure leaves the mirror covering the real statusline for
    -- the rest of the session. Defer the close so it runs outside that lock.
    local function close_statusline()
        if statusline and vim.api.nvim_win_is_valid(statusline) then
            pcall(vim.api.nvim_win_close, statusline, true)
        end
    end
    -- The mirrored statusline belongs to the parent window. Close it with
    -- the parent instead of painting a dead window until the input ends.
    local parent_closed_autocmd = vim.api.nvim_create_autocmd("WinClosed", {
        pattern = tostring(parent),
        callback = function()
            vim.schedule(close_statusline)
        end,
    })
    -- Last typed text, kept so a cancelled line can enter history like the
    -- native cmdline does on Esc and C-c.
    local cancelled_text = ""
    local win = snacks.input({
        prompt = "",
        default = prefix,
        win = {
            expand = false,
            keys = {
                c_ctrl_c = { "<c-c>", "cancel", mode = { "i", "n" } },
            },
            on_close = function()
                pcall(vim.api.nvim_del_autocmd, parent_closed_autocmd)
                clear_selection(selection)
                clear_preview(parent_buf)
                clear_peek(parent_buf)
                vim.o.cmdheight = cmdheight
                vim.schedule(close_statusline)
            end,
        },
    }, function(text)
        if not text then
            if cancelled_text:match "%S" then
                vim.fn.histadd(":", cancelled_text)
            end
            return
        end
        if text ~= "" then
            -- Snacks restores the parent window before confirming, unless
            -- it was closed while the input was open. Land on a window
            -- showing the parent buffer so the command acts there, and
            -- refuse to run it in some other buffer when none is left.
            -- The parent itself wins over win_findbuf, which returns the
            -- first window only and picks the wrong one when a split shows
            -- the same buffer twice.
            local target
            if
                vim.api.nvim_win_is_valid(parent)
                and vim.api.nvim_win_get_buf(parent) == parent_buf
            then
                target = parent
            else
                target = vim.fn.win_findbuf(parent_buf)[1]
            end
            if not target or not vim.api.nvim_win_is_valid(target) then
                vim.notify(
                    "Parent window closed, command not executed",
                    vim.log.levels.WARN
                )
                return
            end
            vim.api.nvim_set_current_win(target)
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
        cancelled_text = text
        -- A substitute with a typed pattern previews its matches, and the
        -- native cmdline drops the Visual highlight at that point. The
        -- range highlight returns while the pattern is still empty.
        clear_selection(selection)
        local _, substitute_rest = text:match "^(.-)s([^%w%s].*)$"
        local pattern = substitute_rest
            and scan_segment(
                substitute_rest:sub(2),
                1,
                substitute_rest:sub(1, 1)
            )
        if pattern == nil or pattern == "" then
            paint_selection(selection)
            update_range_peek(text, parent_buf, selection)
        else
            clear_peek(parent_buf)
        end
        update_preview(text, {
            buf = parent_buf,
            first = selection and selection.row1 or parent_line,
            last = selection and selection.row2 or parent_line,
            current = parent_line,
            linecount = vim.api.nvim_buf_line_count(parent_buf),
        })
    end
    -- Snacks forces leftcol to 0 and widens the window for long input.
    -- Keep the cursor visible instead, like the native cmdline scrolls.
    local function follow_cursor()
        if not win.win or not vim.api.nvim_win_is_valid(win.win) then
            return
        end
        local col = vim.api.nvim_win_get_cursor(win.win)[2]
        local width = vim.api.nvim_win_get_width(win.win)
        local view = vim.api.nvim_win_call(win.win, function()
            return vim.fn.winsaveview()
        end)
        local leftcol = view.leftcol or 0
        local target
        if col < leftcol then
            target = col
        elseif col >= leftcol + width then
            target = col - width + 11
        end
        if target then
            vim.api.nvim_win_call(win.win, function()
                vim.fn.winrestview { leftcol = target }
            end)
        end
    end
    refresh_preview()
    update_symbol(win)
    vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
        buffer = win.buf,
        callback = function()
            update_symbol(win)
            refresh_preview()
            follow_cursor()
        end,
    })
    -- Navigate the native : history, so entries are shared with q:, @: and
    -- across sessions. Up and Down search by the current line as a prefix,
    -- like the native cmdline. PageUp and PageDown step without searching.
    -- Edited lines are kept per position, so stepping away and back does
    -- not lose them.
    local position = 0
    local saved = {}
    -- The prefix stays the line typed when navigation started, so repeated
    -- Up keeps searching with it instead of the recalled entry.
    local search_prefix
    local function recall(text)
        vim.api.nvim_buf_set_lines(win.buf, 0, -1, false, { text })
        vim.api.nvim_win_set_cursor(win.win, { 1, #text })
        update_symbol(win)
    end
    local function step(delta, plain)
        if not win.win or not vim.api.nvim_win_is_valid(win.win) then
            return
        end
        if position == 0 and delta < 0 then
            search_prefix = vim.api.nvim_get_current_line()
        end
        saved[position] = vim.api.nvim_get_current_line()
        local prefix = plain and "" or (search_prefix or "")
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
            search_prefix = nil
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
    -- Esc keeps the prompt modal on purpose: Insert goes to Normal, where
    -- motions, Visual selection, and a second Esc to cancel all work. C-c
    -- is the one-key cancel, like the native cmdline.
    local function insert_at_cursor(text)
        if
            text == ""
            or not win.win
            or not vim.api.nvim_win_is_valid(win.win)
        then
            return
        end
        local cursor = vim.api.nvim_win_get_cursor(win.win)
        local line = vim.api.nvim_buf_get_lines(
            win.buf,
            cursor[1] - 1,
            cursor[1],
            false
        )[1] or ""
        local col = cursor[2]
        vim.api.nvim_buf_set_lines(
            win.buf,
            cursor[1] - 1,
            cursor[1],
            false,
            { line:sub(1, col) .. text .. line:sub(col + 1) }
        )
        vim.api.nvim_win_set_cursor(win.win, { cursor[1], col + #text })
    end
    -- Percent, alternate file, and cursor objects come from the parent
    -- snapshot. Other registers insert their text without line breaks, and
    -- the expression register delegates to the prompt builtin.
    vim.keymap.set("i", "<C-r>", function()
        local reg = vim.fn.getcharstr()
        if reg == "\27" then
            return
        end
        if reg == "=" then
            vim.api.nvim_feedkeys(
                vim.api.nvim_replace_termcodes("<C-r>=", true, false, true),
                "mt",
                false
            )
            return
        end
        if reg == "\18" or reg == "\15" then
            reg = vim.fn.getcharstr()
            if reg == "\27" then
                return
            end
        end
        local text
        if reg == "%" then
            text = parent_context.percent
        elseif reg == "#" then
            text = parent_context.alternate
        elseif reg == "\6" then
            text = parent_context.cfile
        elseif reg == "\16" then
            text = parent_context.cfile_path
        elseif reg == "\23" then
            text = parent_context.cword
        elseif reg == "\1" then
            text = parent_context.cWORD
        elseif reg == "\12" then
            text = parent_context.cline
        else
            text = vim.fn.getreg(reg)
        end
        insert_at_cursor((text or ""):gsub("\n", ""))
    end, { buffer = win.buf, silent = true })
    -- Cmdline completion keys that Insert mode does not provide. Matches
    -- come from the same whole-line completion as the popup.
    local function completion_context()
        local start = M.complete(1, "")
        local col = vim.api.nvim_win_get_cursor(win.win)[2]
        local line = vim.api.nvim_get_current_line()
        local base = line:sub(start + 1, col)
        return start, col, base, M.complete(0, base)
    end
    vim.keymap.set("i", "<C-l>", function()
        local _, _, base, items = completion_context()
        if #items == 0 then
            return
        end
        local common = items[1]
        for i = 2, #items do
            local n = 0
            while
                n < #common
                and common:sub(n + 1, n + 1) == items[i]:sub(n + 1, n + 1)
            do
                n = n + 1
            end
            common = common:sub(1, n)
        end
        if #common > #base then
            insert_at_cursor(common:sub(#base + 1))
        end
    end, { buffer = win.buf, silent = true })
    vim.keymap.set("i", "<C-d>", function()
        local _, _, _, items = completion_context()
        if #items > 0 then
            vim.notify(table.concat(items, "  "))
        end
    end, { buffer = win.buf, silent = true })
    vim.keymap.set("i", "<C-a>", function()
        local start, col, _, items = completion_context()
        if #items == 0 then
            move_cursor(false)
            return
        end
        local line = vim.api.nvim_get_current_line()
        local joined = table.concat(items, " ")
        vim.api.nvim_buf_set_lines(
            win.buf,
            0,
            1,
            false,
            { line:sub(1, start) .. joined .. line:sub(col + 1) }
        )
        vim.api.nvim_win_set_cursor(win.win, { 1, start + #joined })
    end, { buffer = win.buf, silent = true })
    -- In Normal mode of the prompt, C-r would redo. Route it through Insert
    -- mode instead, where it inserts a register like the native cmdline.
    vim.keymap.set("n", "<C-r>", function()
        -- The i flag puts these at the front of the typeahead, ahead of
        -- keys that were already queued behind the original C-r.
        vim.api.nvim_feedkeys(
            "i" .. vim.api.nvim_replace_termcodes("<C-r>", true, false, true),
            "mit",
            false
        )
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
