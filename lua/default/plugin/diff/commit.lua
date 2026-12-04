-- DiffCommit: edit a file, watch its diff, and commit it from one tab.
--
-- Layout: left column holds the editable file on top and its diff below,
-- the right column holds a panel listing the files the next commit takes.
-- The VCS decides what a commit takes: git the index, hg the file's working
-- changes, jj the whole working-copy change.

local api = vim.api
local panel_module = require "default.plugin.diff.panel"
local sources = require "default.plugin.diff.sources"
local vcssigns = require "default.plugin.vcssigns"
local blame = require "default.plugin.vcssigns.blame"

local M = {}

local session = nil
local augroup = api.nvim_create_augroup("diff-commit", { clear = true })

local function run(args)
    local result = vim.system(args, { text = true }):wait()
    local out = vim.split(result.stdout or "", "\n", { trimempty = true })
    return result.code == 0, out
end

local function notify(msg, level)
    if msg then
        vim.notify("DiffCommit: " .. msg, level or vim.log.levels.ERROR)
    end
end

local function rel(path)
    return sources.relative(path, session.vcs) or path
end

--- The vcssigns backend for the editor buffer.
local function backend_for()
    return vcssigns.state(session.editor_buf)
end

--- Files the next commit takes, per VCS.
local function commit_entries()
    if session.vcs == "git" then
        local ok, out =
            run { "git", "-C", session.root, "diff", "--cached", "--name-only" }
        if not ok then
            return {}
        end
        local entries = {}
        for _, f in ipairs(out) do
            entries[#entries + 1] = { file = f, label = "A  " .. f }
        end
        return entries
    end
    if session.vcs == "jj" then
        local ok, out = run {
            "jj",
            "-R",
            session.root,
            "diff",
            "--color=never",
            "--git",
            "-r",
            "@",
        }
        if not ok then
            return {}
        end
        local seen, entries = {}, {}
        for _, l in ipairs(out) do
            local f = l:match "^diff %-%-git a/(.+) b/"
            if f and not seen[f] then
                seen[f] = true
                entries[#entries + 1] = { file = f, label = "M  " .. f }
            end
        end
        return entries
    end
    local entries = {}
    for _, entry in ipairs(sources.status(session.path, session.vcs)) do
        entries[#entries + 1] = {
            file = entry.file,
            label = (entry.status or "M") .. "  " .. entry.file,
        }
    end
    return entries
end

local function base_lines()
    local relpath = rel(session.path)
    if session.vcs == "git" then
        local _, out =
            run { "git", "-C", session.root, "show", "HEAD:" .. relpath }
        return out
    end
    if session.vcs == "hg" then
        local _, out =
            run { "hg", "-R", session.root, "cat", "-r", ".", relpath }
        return out
    end
    local _, out =
        run { "jj", "-R", session.root, "file", "show", "-r", "@-", relpath }
    if #out == 0 then
        _, out = run { "jj", "-R", session.root, "cat", "-r", "@-", relpath }
    end
    return out
end

--- Rebuild the bottom diff from the base against the editor buffer.
local function refresh_diff()
    if not session or not api.nvim_buf_is_valid(session.diff_buf) then
        return
    end
    local cur = api.nvim_buf_get_lines(session.editor_buf, 0, -1, false)
    local text = vim.diff(
        table.concat(base_lines(), "\n"),
        table.concat(cur, "\n"),
        { result_type = "unified", ctxlen = 3 }
    ) or ""
    vim.bo[session.diff_buf].modifiable = true
    api.nvim_buf_set_lines(
        session.diff_buf,
        0,
        -1,
        false,
        vim.split(text, "\n")
    )
    vim.bo[session.diff_buf].modifiable = false
end

local function refresh_panel()
    if not session or not session.panel then
        return
    end
    session.panel.refresh(commit_entries())
end

--- Drop caches so signs, word diff, and hunks recompute after the history
--- a line belongs to changed.
local function refresh_state()
    if session then
        blame.clear_cache(session.editor_buf)
        local backend = vcssigns.state(session.editor_buf)
        if backend and backend.invalidate then
            backend.invalidate(session.editor_buf)
        end
    end
    refresh_panel()
    refresh_diff()
end

local function ask_message()
    local answer
    vim.ui.input({ prompt = "Commit message: " }, function(input)
        answer = input
    end)
    return answer ~= nil and answer ~= "" and answer or nil
end

--- Create the commit. git takes the index, hg takes the file, jj takes
--- the whole working-copy change.
local function commit()
    if session.vcs == "git" then
        local ok, out =
            run { "git", "-C", session.root, "diff", "--cached", "--name-only" }
        if not ok or #out == 0 then
            notify "Nothing staged. Run :DiffCommitAdd first."
            return
        end
        local message = ask_message()
        if not message then
            return
        end
        run { "git", "-C", session.root, "commit", "-m", message }
    elseif session.vcs == "hg" then
        local message = ask_message()
        if not message then
            return
        end
        run { "hg", "-R", session.root, "commit", "-m", message, session.path }
    else
        notify "jj commits through :DiffCommitAdd."
        return
    end
    refresh_panel()
    refresh_diff()
end

--- Move the current file into the next commit.
function M.add()
    if not session then
        return
    end
    if session.vcs == "git" then
        run { "git", "-C", session.root, "add", "--", rel(session.path) }
    elseif session.vcs == "hg" then
        local ok, out = run { "hg", "-R", session.root, "status", session.path }
        local state = ok and out[1] and out[1]:sub(1, 1) or "M"
        if state == "?" then
            run { "hg", "-R", session.root, "add", session.path }
        else
            notify "hg has no staging area. Save to commit this file."
            return
        end
    else
        local message = ask_message()
        if not message then
            return
        end
        local ok, out = run {
            "jj",
            "-R",
            session.root,
            "diff",
            "--color=never",
            "--git",
            "-r",
            "@",
        }
        local others, relpath = {}, rel(session.path)
        if ok then
            for _, l in ipairs(out) do
                local f = l:match "^diff %-%-git a/(.+) b/"
                if f and f ~= relpath then
                    others[#others + 1] = f
                end
            end
        end
        if #others > 0 then
            notify(
                "jj working copy also changes "
                    .. table.concat(others, ", ")
                    .. ". Commit those first."
            )
            return
        end
        run { "jj", "-R", session.root, "commit", "-m", message }
    end
    refresh_state()
end

--- Put the current file back to its committed state.
function M.restore()
    if not session then
        return
    end
    local backend = vcssigns.state(session.editor_buf)
    if backend then
        backend.reset_buffer(session.editor_buf)
    end
    refresh_state()
end

--- Stage (or for hg and jj, commit) the hunk in the given range.
function M.stage_hunk(line1, line2)
    if not session then
        return
    end
    local backend = vcssigns.state(session.editor_buf)
    if not backend then
        return
    end
    local message
    if session.vcs ~= "git" then
        message = ask_message()
        if not message and session.vcs == "hg" then
            return
        end
    end
    notify(backend.stage_selection(session.editor_buf, line1, line2, message))
    refresh_state()
end

--- Revert the hunk in the given range to its base version.
function M.reset_hunk(line1, line2)
    if not session then
        return
    end
    local backend = vcssigns.state(session.editor_buf)
    if not backend then
        return
    end
    notify(backend.reset_selection(session.editor_buf, line1, line2))
    refresh_state()
end

local function close()
    if session and api.nvim_tabpage_is_valid(session.tab) then
        vim.cmd(
            ("tabclose %d"):format(api.nvim_tabpage_get_number(session.tab))
        )
    end
    session = nil
end

--- The open commit view, for tests and future keymaps.
--- @return table?
function M.view()
    return session
end

--- Close the commit view when the current tab is its tab, so a shared
--- command like DiffClose can end either session.
--- @return boolean closed
function M.close_current()
    if session and session.tab == api.nvim_get_current_tabpage() then
        close()
        return true
    end
    return false
end

--- Open the commit view for {path}, defaulting to the current buffer.
--- @param path string?
function M.open(path)
    close()
    path = path and vim.fn.fnamemodify(path, ":p") or api.nvim_buf_get_name(0)
    if path == "" then
        notify "no file to commit"
        return
    end
    local vcs = sources.detect_vcs(path)
    if not vcs then
        notify(path .. " is not in a supported repository")
        return
    end
    local root = sources.root(path, vcs)

    vim.cmd("tabedit " .. vim.fn.fnameescape(path))
    local tab = api.nvim_get_current_tabpage()
    local editor_win = api.nvim_get_current_win()
    local editor_buf = api.nvim_get_current_buf()

    local panel = panel_module.create(
        {},
        function(_, entry)
            local target = vim.fs.normalize(entry.file)
            if not target:match "^/" then
                target = root .. "/" .. target
            end
            api.nvim_win_set_buf(editor_win, vim.fn.bufadd(target))
            session.path = target
            refresh_state()
        end,
        nil,
        {
            split = "belowright vsplit",
            width = 36,
            listing_style = "list",
            hide_decorations = true,
            empty_label = "no files in the next commit",
        }
    )

    api.nvim_set_current_win(editor_win)
    vim.cmd "belowright split"
    local diff_buf = api.nvim_create_buf(false, true)
    api.nvim_win_set_buf(api.nvim_get_current_win(), diff_buf)
    vim.bo[diff_buf].bufhidden = "wipe"
    vim.bo[diff_buf].filetype = "diff"
    api.nvim_set_current_win(editor_win)

    session = {
        tab = tab,
        editor_win = editor_win,
        editor_buf = editor_buf,
        diff_buf = diff_buf,
        panel = panel,
        path = path,
        vcs = vcs,
        root = root,
    }

    api.nvim_clear_autocmds { group = augroup, buffer = editor_buf }
    api.nvim_create_autocmd("BufWritePost", {
        group = augroup,
        buffer = editor_buf,
        callback = function()
            commit()
        end,
    })
    local pending = nil
    api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
        group = augroup,
        buffer = editor_buf,
        callback = function()
            if pending then
                vim.fn.timer_stop(pending)
            end
            pending = vim.fn.timer_start(200, function()
                pending = nil
                refresh_diff()
            end)
        end,
    })
    api.nvim_create_autocmd("BufWipeout", {
        group = augroup,
        buffer = editor_buf,
        callback = function()
            session = nil
        end,
    })

    refresh_state()
end

api.nvim_create_user_command("DiffCommit", function(opts)
    M.open(opts.args ~= "" and opts.args or nil)
end, { nargs = "?", complete = "file" })

api.nvim_create_user_command("DiffCommitAdd", function()
    M.add()
end, {})

api.nvim_create_user_command("DiffRestore", function()
    M.restore()
end, {})

api.nvim_create_user_command("DiffStageHunk", function(opts)
    M.stage_hunk(opts.line1, opts.line2)
end, { range = true })

api.nvim_create_user_command("DiffResetHunk", function(opts)
    M.reset_hunk(opts.line1, opts.line2)
end, { range = true })

return M
