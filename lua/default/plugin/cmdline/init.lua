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
    -- this input, x executes before the confirm returns, and only the first
    -- line runs, as the native cmdline holds one line.
    local command = text:match "^[^\n]*"
    vim.api.nvim_feedkeys(":" .. command .. "\r", "ntx", false)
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
    update_symbol(win)
    vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
        buffer = win.buf,
        callback = function()
            update_symbol(win)
        end,
    })
    -- Navigate the native : history, so entries are shared with q:, @: and
    -- across sessions. The line being typed is kept and restored when stepping
    -- past the newest entry.
    local position = 0
    local stash = ""
    local function recall(text)
        vim.api.nvim_buf_set_lines(win.buf, 0, -1, false, { text })
        vim.api.nvim_win_set_cursor(win.win, { 1, #text })
        update_symbol(win)
    end
    local function step(delta)
        if not win.win or not vim.api.nvim_win_is_valid(win.win) then
            return
        end
        if position == 0 then
            if delta > 0 then
                return
            end
            stash = vim.api.nvim_get_current_line()
        end
        if delta < 0 then
            local entry = vim.fn.histget(":", position - 1)
            if entry ~= "" then
                position = position - 1
                recall(entry)
            end
        else
            position = position + 1
            recall(position == 0 and stash or vim.fn.histget(":", position))
        end
    end
    vim.keymap.set({ "i", "n" }, "<Up>", function()
        step(-1)
    end, { buffer = win.buf, silent = true })
    vim.keymap.set({ "i", "n" }, "<Down>", function()
        step(1)
    end, { buffer = win.buf, silent = true })
    return win
end

vim.keymap.set("n", ":", function()
    local count = vim.v.count
    M.open(count > 0 and (".,.+" .. (count - 1)) or "")
end, { desc = "Command line", silent = true })

-- The marks prefill matches the native cmdline, so a recalled substitute
-- reapplies to the current selection instead of the typed line numbers.
vim.keymap.set("x", ":", function()
    M.open "'<,'>"
end, { desc = "Command line range", silent = true })
-- }}}
return M
