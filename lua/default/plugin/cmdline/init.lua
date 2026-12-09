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
    vim.fn.histadd(":", text)
    -- The Ex abbreviation :mes and friends resolve to :messages too.
    local word = text:match "^[%d,%.%+%-%s]*([%a]+)%s*$"
    local messages = "messages"
    if word and #word >= 3 and messages:sub(1, #word) == word then
        M.messages()
        return
    end
    local ok, err = pcall(vim.cmd, text)
    if not ok then
        -- vim.cmd appends a Lua traceback, the cmdline shows only the message.
        vim.notify(err:match "^[^\n]*", vim.log.levels.ERROR)
    end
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

--- Open the command line input, prefilled with an optional Ex range.
---@param prefix? string
---@return snacks.win?
function M.open(prefix)
    prefix = prefix or ""
    if vim.bo.filetype == "snacks_input" then
        return
    end
    local parent = vim.api.nvim_get_current_win()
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

vim.keymap.set("x", ":", function()
    local first, last = vim.fn.line "v", vim.fn.line "."
    if first > last then
        first, last = last, first
    end
    M.open(first .. "," .. last)
end, { desc = "Command line range", silent = true })
-- }}}
return M
