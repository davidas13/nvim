-- Command layout follows diffview.nvim and DiffDirs behavior follows
-- diffview-plus.nvim. See THIRD_PARTY_NOTICES.md for the notices.
local api = vim.api
local sources = require "default.plugin.diff.sources"
local diff = require "default.plugin.diff.diff"
local panel_module = require "default.plugin.diff.panel"
local merge_module = require "default.plugin.diff.merge"
local compare_module = require "default.plugin.diff.compare"
local commit_module = require "default.plugin.diff.commit"
local picker_actions = require "snacks.picker.actions"

local M = {}

local original_picker_jump = picker_actions.jump

local function in_diff_tab()
    local tab = api.nvim_get_current_tabpage()
    return vim.fn.gettabvar(
        api.nvim_tabpage_get_number(tab),
        "diffexplorer_title",
        ""
    ) ~= ""
end

local function guarded_picker_jump(picker, item, action)
    if not in_diff_tab() then
        return original_picker_jump(picker, item, action)
    end
    local items = picker:selected { fallback = true }
    if #items == 0 then
        return
    end
    local selected = items[1]
    if not selected.file or selected.file == "" then
        return
    end
    picker:close()
    vim.cmd(("tabedit %s"):format(vim.fn.fnameescape(selected.file)))
    local pos = selected.pos
    if pos and pos[1] > 0 then
        api.nvim_win_set_cursor(0, { pos[1], pos[2] or 0 })
    end
end

picker_actions.jump = guarded_picker_jump

local DEFAULT_PROFILES = {
    working = { before = { vcs = "head" }, after = "worktree" },
    staged = { before = { vcs = "head" }, after = { vcs = "index" } },
    unstaged = { before = { vcs = "index" }, after = "worktree" },
}

local DEFAULT_REDIRECTS = {
    e = "tabedit",
    edit = "tabedit",
    sp = "tabedit",
    split = "tabedit",
    vs = "tabedit",
    vsplit = "tabedit",
    new = "tabnew",
    vnew = "tabnew",
    help = "tab help",
    h = "tab help",
}

local config = {
    default_profile = "working",
    profiles = {},
    listing_style = "tree", -- or list
    tree_style = "unicode", -- or ascii
    tree_indent = { branch = 1, vertical = 2 },
    page_size = 100,
    log_paging = "stream",
    log_chunk = 200,
    log_max_count = 5000,
    log_order = "date",
    panel_width = 50,
    panel_height = 5,
    tab_title = "Diff",
    history_tab_title = "DiffHistory",
    log_tab_title = "DiffLog",
    merge_tab_title = "DiffMerge",
    diff_files_tab_title = "DiffFiles",
    diff_dirs_tab_title = "DiffDirs",
    redirect_commands = {},
}

local views = {}

local BLOCKED_WINDOW_KEYS = {}
do
    local plain = "HJKLTbpPwWrRxSsvnqcozfF_+="
    for ch in plain:gmatch "." do
        table.insert(BLOCKED_WINDOW_KEYS, "<C-w>" .. ch)
    end
    vim.list_extend(BLOCKED_WINDOW_KEYS, {
        "<C-w><LT>",
        "<C-w><GT>",
        "<C-w><C-w>",
        "<C-w><C-s>",
        "<C-w><C-v>",
        "<C-w><C-n>",
        "<C-w><C-q>",
        "<C-w><C-c>",
        "<C-w><C-o>",
        "<C-w><C-r>",
        "<C-w><C-t>",
        "<C-w><C-b>",
        "<C-w><C-p>",
        "<C-w><C-x>",
        "<C-w><C-z>",
        "<C-w><C-]>",
        "<C-w><CR>",
        "<C-w>}",
        "<C-w>g}",
        "<C-w>gf",
        "<C-w>gF",
        "<C-w>gt",
        "<C-w>gT",
        "<C-w>g]",
        "<C-w>g<C-]>",
    })
end

local blocked_buffers = setmetatable({}, { __mode = "k" })

local function block_window_keys(buf)
    if not buf or not api.nvim_buf_is_valid(buf) or blocked_buffers[buf] then
        return
    end
    blocked_buffers[buf] = true
    for _, lhs in ipairs(BLOCKED_WINDOW_KEYS) do
        api.nvim_buf_set_keymap(buf, "n", lhs, "<Nop>", {
            noremap = true,
            silent = true,
        })
    end
end

local function block_diff_tab(tab)
    if not api.nvim_tabpage_is_valid(tab) then
        return
    end
    for _, win in ipairs(api.nvim_tabpage_list_wins(tab)) do
        block_window_keys(api.nvim_win_get_buf(win))
    end
end

function M.setup(opts)
    opts = opts or {}
    config.default_profile = opts.default_profile or config.default_profile
    config.listing_style = opts.listing_style or config.listing_style
    config.tree_style = opts.tree_style or config.tree_style
    config.tree_indent = opts.tree_indent
            and vim.tbl_deep_extend(
                "force",
                { branch = 2, vertical = 3 },
                opts.tree_indent
            )
        or config.tree_indent
    config.page_size = opts.page_size or config.page_size
    config.log_paging = opts.log_paging or config.log_paging
    config.log_chunk = opts.log_chunk or config.log_chunk
    config.log_max_count = opts.log_max_count or config.log_max_count
    config.log_order = opts.log_order or config.log_order
    config.panel_width = opts.panel_width or config.panel_width
    config.panel_height = opts.panel_height or config.panel_height
    config.tab_title = opts.tab_title or config.tab_title
    config.history_tab_title = opts.history_tab_title
        or config.history_tab_title
    config.log_tab_title = opts.log_tab_title or config.log_tab_title
    config.merge_tab_title = opts.merge_tab_title or config.merge_tab_title
    config.diff_files_tab_title = opts.diff_files_tab_title
        or config.diff_files_tab_title
    config.diff_dirs_tab_title = opts.diff_dirs_tab_title
        or config.diff_dirs_tab_title
    config.redirect_commands = vim.tbl_deep_extend(
        "force",
        DEFAULT_REDIRECTS,
        opts.redirect_commands or {}
    )
    config.profiles =
        vim.tbl_deep_extend("force", DEFAULT_PROFILES, opts.profiles or {})
end

local function apply_project_config()
    local snapshot = vim.deepcopy(config)
    local path = vim.fn.fnamemodify(vim.fn.getcwd() .. "/.nvim.lua", ":p")
    if vim.fn.filereadable(path) ~= 1 then
        return snapshot
    end
    local content = vim.secure.read(path)
    if not content then
        return snapshot
    end
    local chunk, err = load(content, path)
    if not chunk then
        vim.notify("Diff: " .. tostring(err), vim.log.levels.WARN)
        return snapshot
    end
    _G.Diff = M
    local ok, run_err = pcall(chunk)
    _G.Diff = nil
    if not ok then
        vim.notify("Diff: " .. tostring(run_err), vim.log.levels.WARN)
    end
    return snapshot
end

local function set_tab_title(tab, title)
    if api.nvim_tabpage_is_valid(tab) then
        api.nvim_tabpage_set_var(tab, "diffexplorer_title", title)
    end
end

local function titled(base, args)
    if not args or args == "" then
        return base
    end
    return base .. " " .. args
end

local function is_diffexplorer_tab()
    local tab = api.nvim_get_current_tabpage()
    return vim.fn.gettabvar(
        api.nvim_tabpage_get_number(tab),
        "diffexplorer_title",
        ""
    ) ~= ""
end

api.nvim_create_autocmd({ "BufEnter", "BufWinEnter", "WinEnter", "TabEnter" }, {
    callback = function()
        if not is_diffexplorer_tab() then
            return
        end
        block_diff_tab(api.nvim_get_current_tabpage())
    end,
})

local function mark_no_lsp(buf)
    if not buf or not api.nvim_buf_is_valid(buf) then
        return
    end
    if vim.bo[buf].buftype == "" then
        for _, client in ipairs(vim.lsp.get_clients { bufnr = buf }) do
            pcall(vim.lsp.buf_detach_client, buf, client.id)
        end
        return
    end
    vim.b[buf].diffexplorer_no_lsp = true
end

vim.api.nvim_create_autocmd("LspAttach", {
    callback = function(ev)
        if not vim.b[ev.buf].diffexplorer_no_lsp then
            return
        end
        local client = vim.lsp.get_client_by_id(ev.data.client_id)
        if client then
            pcall(vim.lsp.buf_detach_client, ev.buf, client.id)
        end
    end,
})

local function parse_spec(value)
    if
        value == "worktree"
        or value == "head"
        or value == "index"
        or value == "parent"
    then
        return value
    end
    if type(value) == "string" and value:sub(1, 2) == "@/" then
        return { path = value:sub(2) }
    end
    if type(value) == "string" and value:sub(1, 4) == "rev:" then
        return { rev = value:sub(5) }
    end
    return nil
end

function M.parse_args(args)
    local text = tostring(args or "")
    local left, path_text = text:match "^(.-)%s-%-%-%s-(.-)$"
    left = left or text
    path_text = path_text or ""
    local result = { profile = nil, before = nil, after = nil, paths = {} }
    for path in path_text:gmatch "%S+" do
        table.insert(result.paths, path)
    end
    local fallback = config.profiles[config.default_profile]
        or DEFAULT_PROFILES.working
    local has_kv = false
    for key, value in left:gmatch "(%w+)%s*=%s*(%S+)" do
        has_kv = true
        if key == "before" then
            result.before = parse_spec(value)
        elseif key == "after" then
            result.after = parse_spec(value)
        end
    end
    if has_kv then
        result.before = result.before or fallback.before
        result.after = result.after or "worktree"
        return result
    end
    local name = vim.trim(left)
    if name == "" then
        result.profile = config.default_profile
    elseif config.profiles[name] then
        result.profile = name
    elseif name:sub(1, 2) == "@/" then
        result.before = parse_spec(name)
        result.after = "worktree"
    elseif name ~= "" then
        result.before = { rev = name }
        result.after = "worktree"
    else
        result.before = fallback.before
        result.after = "worktree"
    end
    return result
end

local function named_profile(name)
    return config.profiles[name] or DEFAULT_PROFILES[name]
end

local function current_profile(parsed)
    if parsed.profile then
        return parsed.profile, named_profile(parsed.profile)
    end
    return "custom", { before = parsed.before, after = parsed.after }
end

local function cycle(state)
    local names = vim.tbl_keys(config.profiles)
    table.sort(names)
    if #names == 0 then
        return
    end
    local index = 1
    for i, name in ipairs(names) do
        if name == state.name then
            index = i
            break
        end
    end
    state.name = names[index % #names + 1]
    state.profile = named_profile(state.name)
end

local function changed_files(paths)
    local probe = vim.fn.getcwd() .. "/__diff_explorer_probe__"
    local vcs = sources.detect_vcs(probe)
    if not vcs then
        return {}
    end
    local entries = sources.status(probe, vcs)
    if not paths or #paths == 0 then
        return entries
    end
    local filtered = {}
    for _, entry in ipairs(entries) do
        local rel = sources.relative(entry.file, vcs) or entry.file
        for _, path in ipairs(paths) do
            local wanted = path:gsub("/$", "")
            if rel == wanted or rel:find(wanted .. "/", 1, true) then
                table.insert(filtered, entry)
                break
            end
        end
    end
    return filtered
end

local function primary_panel(view)
    if view.panels and view.panels[1] then
        return view.panels[1]
    end
    return view.panel
end

local function panel_wins(view)
    if view.panels then
        local wins = {}
        for _, panel in ipairs(view.panels) do
            if panel and api.nvim_win_is_valid(panel.win) then
                table.insert(wins, panel.win)
            end
        end
        return wins
    end
    return view.panel and { view.panel.win } or {}
end

local function window_group(view)
    if view.merge then
        return nil
    end
    local wins
    if view.pane then
        wins = { view.pane.base_win, view.pane.work_win }
    elseif view.compare then
        wins = view.compare.wins
    else
        return nil
    end
    if #wins ~= 2 then
        return nil
    end
    for _, win in ipairs(wins) do
        if not api.nvim_win_is_valid(win) then
            return nil
        end
    end
    local panels = panel_wins(view)
    return { wins = wins, panels = panels, panel = panels[1] }
end

local function contains(list, value)
    for _, item in ipairs(list) do
        if item == value then
            return true
        end
    end
    return false
end

function M.rebalance(tab, source)
    local view = views[tab]
    if not view then
        return
    end
    local group = window_group(view)
    if not group then
        return
    end
    local panel_row = group.panel and api.nvim_win_get_position(group.panel)[1]
    local diff_row = api.nvim_win_get_position(group.wins[1])[1]
    if group.panel and diff_row > panel_row then
        local target =
            math.max(1, math.floor((vim.o.columns - 1) / #group.wins))
        for _, win in ipairs(group.wins) do
            if api.nvim_win_get_width(win) ~= target then
                api.nvim_win_set_width(win, target)
            end
        end
        local panel_height
        if
            (source == group.wins[1] or source == group.wins[2])
            and api.nvim_win_is_valid(source)
        then
            panel_height = math.max(
                1,
                api.nvim_win_get_position(source)[1] - panel_row - 1
            )
        elseif not contains(group.panels, source) then
            panel_height = math.max(1, config.panel_height)
        end
        if panel_height then
            for _, win in ipairs(group.panels) do
                if api.nvim_win_get_height(win) ~= panel_height then
                    api.nvim_win_set_height(win, panel_height)
                end
            end
        end
        return
    end
    local separators = group.panel and 2 or 1
    local target
    local panel_width
    if
        not group.panel
        or source == group.wins[1]
        or source == group.wins[2]
    then
        target = source
                and api.nvim_win_is_valid(source)
                and api.nvim_win_get_width(source)
            or math.max(
                1,
                math.floor((vim.o.columns - separators) / #group.wins)
            )
        target = math.max(1, target)
        if group.panel then
            panel_width =
                math.max(1, vim.o.columns - separators - target * #group.wins)
        end
    else
        panel_width = group.panel and api.nvim_win_get_width(group.panel) or 0
        target = math.max(
            1,
            math.floor((vim.o.columns - separators - panel_width) / #group.wins)
        )
    end

    for _, win in ipairs(group.wins) do
        local current = api.nvim_win_get_width(win)
        if current ~= target then
            api.nvim_win_set_width(win, target)
        end
    end
    if panel_width and panel_width > 0 then
        for _, win in ipairs(group.panels) do
            if api.nvim_win_get_width(win) ~= panel_width then
                api.nvim_win_set_width(win, panel_width)
            end
        end
    end
end

local rebalancing = false
vim.api.nvim_create_autocmd("WinResized", {
    callback = function()
        if rebalancing then
            return
        end
        local tab = api.nvim_get_current_tabpage()
        local view = views[tab]
        if not view then
            return
        end
        local group = window_group(view)
        if not group then
            return
        end
        local changed = vim.v.event.windows or {}
        local source
        if group.panel and contains(changed, group.panel) then
            source = group.panel
        else
            for _, win in ipairs(changed) do
                if contains(group.wins, win) then
                    source = win
                    break
                end
            end
        end
        if not source then
            return
        end
        rebalancing = true
        M.rebalance(tab, source)
        vim.schedule(function()
            rebalancing = false
        end)
    end,
})

function M.open(args)
    local config_snapshot = apply_project_config()
    local parsed = M.parse_args(args)
    local name, profile = current_profile(parsed)
    local state = { name = name, profile = profile, paths = parsed.paths }
    local pane = diff.create_pane()
    local session = {
        tab = pane.tab,
        pane = pane,
        state = state,
        panel = nil,
        layout = "left",
    }

    local function show(file)
        state.file = file
        local vcs = sources.detect_vcs(file)
        local before = vcs
                and sources.read_side(state.profile.before, file, vcs)
            or ""
        local work_buf = diff.show_file(pane, file, before)
        mark_no_lsp(work_buf)
    end

    local function build_panel()
        api.nvim_set_current_win(pane.base_win)
        session.panel = panel_module.create(
            changed_files(state.paths),
            function(file)
                pcall(show, file)
            end,
            function()
                cycle(state)
                if state.file then
                    pcall(show, state.file)
                end
            end,
            {
                listing_style = config.listing_style,
                tree_style = config.tree_style,
                tree_indent = config.tree_indent,
                width = config.panel_width,
                page_size = config.page_size,
                cwd = vim.fn.getcwd(),
                on_dir = function()
                    diff.clear(pane)
                end,
                on_layout = function()
                    M.set_layout()
                end,
            }
        )
        mark_no_lsp(pane.base_buf)
        mark_no_lsp(session.panel.buf)
        if session.panel.entries[1] then
            pcall(show, session.panel.entries[1].file)
        end
        api.nvim_set_current_win(session.panel.win)
    end

    session.show = show
    session.build_panel = build_panel
    session.refresh_panel = function()
        if session.panel then
            session.panel.refresh(changed_files(state.paths))
            api.nvim_set_current_win(session.panel.win)
        end
    end
    build_panel()
    diff.equalize_wins(pane.base_win, pane.work_win, config.panel_width)
    set_tab_title(pane.tab, titled(config.tab_title, args))
    views[pane.tab] = session
    block_diff_tab(pane.tab)
    config = config_snapshot
    return session.panel
end

local function log_view(args, use_graph)
    local config_snapshot = apply_project_config()
    local file = vim.trim(tostring(args or ""))
    if file == "" then
        file = api.nvim_buf_get_name(api.nvim_get_current_buf())
    end
    if file == "" or vim.fn.filereadable(file) ~= 1 then
        vim.notify("Diff: file not found", vim.log.levels.WARN)
        config = config_snapshot
        return
    end
    local vcs = sources.detect_vcs(file)
    if not vcs then
        vim.notify("Diff: no repository", vim.log.levels.WARN)
        config = config_snapshot
        return
    end
    local pane = diff.create_pane()
    local session = {
        tab = pane.tab,
        pane = pane,
        layout = "left",
        state = {
            name = "working",
            profile = { before = { vcs = "head" }, after = "worktree" },
        },
        panel = nil,
    }
    local function show(entry)
        local before = entry
                and entry.rev
                and sources.at_rev(file, vcs, entry.rev)
            or ""
        diff.show_file(pane, file, before)
        mark_no_lsp(pane.base_buf)
    end
    api.nvim_set_current_win(pane.base_win)
    local entries = use_graph
            and sources.log_graph(
                file,
                vcs,
                config.tree_style,
                config.tree_indent
            )
        or sources.history(file, vcs)
    session.panel = panel_module.create(
        entries,
        function(_, entry)
            pcall(show, entry)
        end,
        nil,
        {
            listing_style = "list",
            tree_style = config.tree_style,
            tree_indent = config.tree_indent,
            width = config.panel_width,
            page_size = config.page_size,
            cwd = vim.fn.getcwd(),
            hide_decorations = use_graph,
            on_layout = function()
                M.set_layout()
            end,
        }
    )
    mark_no_lsp(session.panel.buf)
    if session.panel.entries[1] then
        pcall(show, session.panel.entries[1])
    end
    diff.equalize_wins(pane.base_win, pane.work_win, config.panel_width)
    local title = use_graph and config.log_tab_title or config.history_tab_title
    set_tab_title(pane.tab, titled(title, args))
    views[pane.tab] = session
    block_diff_tab(pane.tab)
    api.nvim_set_current_win(session.panel.win)
    config = config_snapshot
    return session.panel
end

function M.file_history(args)
    return log_view(args, false)
end

local PREVIEW_DELAY = 50

function M.repo_log()
    local config_snapshot = apply_project_config()
    local probe = vim.fn.getcwd() .. "/__diff_explorer_probe__"
    local vcs = sources.detect_vcs(probe)
    if not vcs then
        vim.notify("Diff: no repository", vim.log.levels.WARN)
        config = config_snapshot
        return
    end
    local session_log_order = config.log_order
    sources.set_log_order(session_log_order)
    local stream = config.log_paging == "stream"
    local chunk_mode = config.log_paging == "chunk"
    local stream_style = config.tree_style
    local stream_vcs = vcs
    local stream_chunk = math.max(1, config.log_chunk)
    local chunk_limit = math.max(1, config.log_max_count)
    local stream_has_more = false
    local stream_total_rows = 0
    local chunk_has_more = false
    local stream_children = (stream or chunk_mode)
            and sources.repo_log_child_index(vcs)
        or nil
    local graph_entries
    if stream then
        stream_total_rows = sources.repo_log_total_rows(vcs)
        local initial_rows = math.max(200, stream_chunk * 2)
        graph_entries, stream_has_more = sources.repo_log_rows(
            vcs,
            stream_style,
            config.tree_indent,
            1,
            initial_rows,
            stream_children
        )
        if stream_total_rows > 0 then
            stream_has_more = #graph_entries < stream_total_rows
        end
    elseif chunk_mode then
        graph_entries, chunk_has_more = sources.repo_log_graph_chunk(
            vcs,
            stream_style,
            config.tree_indent,
            1,
            chunk_limit,
            stream_children
        )
    else
        graph_entries =
            sources.repo_log_graph(vcs, config.tree_style, config.tree_indent)
    end
    if #graph_entries == 0 then
        vim.notify("Diff: no commits", vim.log.levels.WARN)
        config = config_snapshot
        return
    end
    local pane = diff.create_pane()
    local selected = {
        rev = graph_entries[1].rev,
        file = nil,
        files_row = 1,
    }
    local session = {
        tab = pane.tab,
        pane = pane,
        layout = "left",
        panels = {},
        state = { name = "log", profile = nil },
    }
    local chunk_start = 1

    local function refresh_graph_chunk(offset)
        sources.set_log_order(session_log_order)
        local start = math.max(1, offset)
        local entries, has_more = sources.repo_log_graph_chunk(
            stream_vcs,
            stream_style,
            config.tree_indent,
            start,
            chunk_limit,
            stream_children
        )
        if #entries == 0 and start > 1 then
            return false
        end
        chunk_start = start
        graph_entries = entries
        chunk_has_more = has_more
        local graph_panel = session.panels[1]
        if not graph_panel then
            return true
        end
        graph_panel.refresh(entries)
        if api.nvim_win_is_valid(graph_panel.win) then
            api.nvim_set_current_win(graph_panel.win)
            graph_panel.select_index(1)
        end
        return true
    end

    local function commit_files()
        return sources.commit_files(selected.rev, vcs)
    end

    local function show_file(entry)
        if not entry or not entry.file or entry.file == "" then
            return
        end
        local before = selected.rev
                and sources.at_rev(entry.file, vcs, selected.rev)
            or ""
        local work_buf = diff.show_file(pane, entry.file, before)
        mark_no_lsp(work_buf)
    end

    local function show_commit_summary(entry)
        local files = commit_files()
        local left = {
            "commit  " .. (entry.full or ""),
            "rev     " .. (entry.rev or ""),
            "author  " .. (entry.author or ""),
            "date    " .. (entry.date or ""),
            "files   " .. #files,
        }
        if entry.parents and #entry.parents > 0 then
            table.insert(left, "parents " .. table.concat(entry.parents, " "))
        end
        if entry.branch_names and #entry.branch_names > 0 then
            table.insert(
                left,
                "branch  " .. table.concat(entry.branch_names, " | ")
            )
        end
        if entry.tags and #entry.tags > 0 then
            table.insert(left, "tag     " .. table.concat(entry.tags, " | "))
        end
        local right = {}
        local body = sources.commit_body(selected.rev, vcs)
        if body ~= "" then
            for line in vim.gsplit(body, "\n", { plain = true }) do
                table.insert(right, line)
            end
        elseif entry.desc and entry.desc ~= "" then
            table.insert(right, entry.desc)
        end
        diff.show_info(pane, left, right)
    end

    local preview_generation = 0

    local function schedule_preview(fn)
        preview_generation = preview_generation + 1
        local generation = preview_generation
        vim.defer_fn(function()
            if generation ~= preview_generation then
                return
            end
            if not api.nvim_tabpage_is_valid(session.tab) then
                return
            end
            fn()
        end, PREVIEW_DELAY)
    end

    session.build_panels = function()
        for _, panel in ipairs(session.panels) do
            pcall(panel.close)
        end
        session.panels = {}
        local splits = session.layout == "top"
                and { "topleft split", "belowright vsplit" }
            or { "topleft vsplit", "belowright split" }
        local function panel_opts(split, empty_label, extra)
            local opts = {
                split = split,
                listing_style = "list",
                tree_style = config.tree_style,
                tree_indent = config.tree_indent,
                width = config.panel_width,
                page_size = config.page_size,
                cwd = vim.fn.getcwd(),
                hide_decorations = true,
                empty_label = empty_label,
                on_layout = function()
                    M.set_layout()
                end,
            }
            return vim.tbl_extend("force", opts, extra or {})
        end
        api.nvim_set_current_win(pane.base_win)
        local graph = panel_module.create(
            graph_entries,
            function(_, entry)
                local files = session.panels[2]
                if
                    entry.row_role ~= "message"
                    and files
                    and #files.entries > 0
                    and api.nvim_win_is_valid(files.win)
                then
                    selected.files_row = api.nvim_win_get_cursor(files.win)[1]
                end
                selected.rev = entry.rev
                selected.file = nil
                if entry.row_role == "message" then
                    files.refresh {}
                    schedule_preview(function()
                        if session.panels[2] ~= files then
                            return
                        end
                        show_commit_summary(entry)
                    end)
                    return
                end
                schedule_preview(function()
                    if session.panels[2] ~= files then
                        return
                    end
                    local entries = commit_files()
                    files.refresh(entries)
                    if #entries == 0 then
                        diff.clear(pane)
                        return
                    end
                    files.select_index(math.min(selected.files_row, #entries))
                end)
            end,
            nil,
            panel_opts(splits[1], nil, stream and {
                stream = true,
                smooth = true,
                chunk_size = stream_chunk,
                row_step = 0,
                total_rows = stream_total_rows,
                has_more = stream_has_more,
                fetch_more = function(offset, count)
                    sources.set_log_order(session_log_order)
                    return sources.repo_log_rows(
                        stream_vcs,
                        stream_style,
                        nil,
                        offset,
                        count,
                        stream_children
                    )
                end,
                prefetch = function(offset, count, on_done)
                    sources.set_log_order(session_log_order)
                    sources.prefetch_repo_log_rows(
                        stream_vcs,
                        stream_style,
                        nil,
                        offset,
                        count,
                        stream_children,
                        on_done
                    )
                end,
            } or (chunk_mode and { page_size = 0 } or nil))
        )
        session.panels[1] = graph
        if chunk_mode then
            local base_set_page = graph.set_page
            graph.set_page = function(page)
                if page > graph.page then
                    if
                        chunk_has_more
                        and refresh_graph_chunk(chunk_start + chunk_limit)
                    then
                        return
                    end
                elseif page < graph.page then
                    if
                        chunk_start > 1
                        and refresh_graph_chunk(chunk_start - chunk_limit)
                    then
                        return
                    end
                end
                base_set_page(page)
            end
        end
        api.nvim_set_current_win(graph.win)
        local files
        files = panel_module.create(commit_files(), function(file)
            selected.file = file
            if api.nvim_win_is_valid(files.win) then
                selected.files_row = api.nvim_win_get_cursor(files.win)[1]
            end
            show_file { file = file }
        end, nil, panel_opts(splits[2], "Commit summary"))
        session.panels[2] = files
        if stream then
            for _, target in ipairs(session.panels) do
                api.nvim_buf_set_keymap(target.buf, "n", "gg", "", {
                    callback = function()
                        graph.go_top()
                    end,
                    desc = "Return to the newest commit",
                })
                api.nvim_buf_set_keymap(target.buf, "n", "G", "", {
                    callback = function()
                        graph.go_bottom()
                    end,
                    desc = "Jump to the oldest commit",
                })
            end
        end
        session.panels[1].session = session
        session.panels[2].session = session
        if #files.entries > 0 then
            files.select_index(1)
        end
        if session.layout == "left" then
            for _, panel in ipairs(session.panels) do
                api.nvim_win_set_width(panel.win, config.panel_width)
                api.nvim_win_set_height(
                    panel.win,
                    math.max(3, math.floor(vim.o.lines / 2))
                )
            end
        else
            for _, panel in ipairs(session.panels) do
                api.nvim_win_set_width(
                    panel.win,
                    math.max(10, math.floor(vim.o.columns / 2))
                )
                api.nvim_win_set_height(
                    panel.win,
                    math.max(1, config.panel_height)
                )
            end
        end
        diff.equalize_wins(
            pane.base_win,
            pane.work_win,
            session.layout == "left" and config.panel_width or 0
        )
        if graph.ensure_visible then
            graph.ensure_visible()
        end
        block_diff_tab(session.tab)
        api.nvim_set_current_win(graph.win)
    end

    session.rebuild_panels = function()
        session.build_panels()
    end

    session.refresh_panel = function()
        sources.set_log_order(session_log_order)
        if stream then
            local entries, more = sources.repo_log_graph_chunk(
                stream_vcs,
                stream_style,
                nil,
                1,
                stream_chunk,
                stream_children
            )
            if session.panels[1] then
                session.panels[1].refresh(entries, more)
            end
        elseif chunk_mode then
            refresh_graph_chunk(1)
        else
            graph_entries = sources.repo_log_graph(
                vcs,
                config.tree_style,
                config.tree_indent
            )
            if session.panels[1] then
                session.panels[1].refresh(graph_entries)
            end
        end
        if session.panels[2] then
            session.panels[2].refresh(commit_files())
        end
    end

    session.build_panels()
    set_tab_title(pane.tab, titled(config.log_tab_title, ""))
    views[pane.tab] = session
    config = config_snapshot
    return session.panels
end

function M.log(args)
    local file = vim.trim(tostring(args or ""))
    if file == "" then
        return M.repo_log()
    end
    return log_view(args, true)
end

function M.merge(args)
    local config_snapshot = apply_project_config()
    local cwd = vim.fn.getcwd()
    local probe = cwd .. "/__diff_explorer_probe__"
    local vcs = sources.detect_vcs(probe)
    if not vcs then
        vim.notify("Diff: no repository", vim.log.levels.WARN)
        config = config_snapshot
        return
    end
    local entries = sources.conflicts(probe, vcs)
    if #entries == 0 then
        vim.notify("Diff: no conflicts", vim.log.levels.WARN)
        config = config_snapshot
        return
    end
    local function sides_for(file)
        local ours, base, theirs = sources.conflict_sides(file, vcs)
        return { ours = ours, base = base, theirs = theirs }
    end
    local merge =
        merge_module.create(entries[1].file, sides_for(entries[1].file))
    local session = {
        tab = merge.tab,
        merge = merge,
        panel = nil,
        state = { name = "merge", profile = nil },
    }
    api.nvim_set_current_win(merge.wins[1])
    session.panel = panel_module.create(
        entries,
        function(file)
            pcall(merge_module.show, merge, file, sides_for(file))
        end,
        nil,
        {
            listing_style = "list",
            tree_style = config.tree_style,
            tree_indent = config.tree_indent,
            width = config.panel_width,
            page_size = config.page_size,
            cwd = cwd,
            on_layout = function()
                M.set_layout()
            end,
        }
    )
    mark_no_lsp(merge.ours_buf)
    mark_no_lsp(merge.base_buf)
    mark_no_lsp(merge.theirs_buf)
    mark_no_lsp(session.panel.buf)
    merge_module.equalize(merge, config.panel_width)
    set_tab_title(merge.tab, config.merge_tab_title)
    views[merge.tab] = session
    block_diff_tab(merge.tab)
    api.nvim_set_current_win(session.panel.win)
    config = config_snapshot
    return session.panel
end

local function two_args(args)
    local left, right = tostring(args or ""):match "^(%S+)%s+(%S+)$"
    return left, right
end

function M.diff_files(args)
    local config_snapshot = apply_project_config()
    local left, right = two_args(args)
    if not left or not right then
        vim.notify("Diff: expected two files", vim.log.levels.WARN)
        config = config_snapshot
        return
    end
    local session = compare_module.files(left, right)
    compare_module.equalize(session, 0)
    set_tab_title(session.tab, titled(config.diff_files_tab_title, args))
    views[session.tab] = {
        tab = session.tab,
        compare = session,
        state = { name = "files", profile = nil },
    }
    block_diff_tab(session.tab)
    config = config_snapshot
    return session
end

function M.diff_dirs(args)
    local config_snapshot = apply_project_config()
    local left, right = two_args(args)
    if not left or not right then
        vim.notify("Diff: expected two directories", vim.log.levels.WARN)
        config = config_snapshot
        return
    end
    local session
    session =
        compare_module.dirs(left, right, config.panel_width, config.page_size, {
            listing_style = config.listing_style,
            tree_style = config.tree_style,
            tree_indent = config.tree_indent,
            on_swap = function(new_left, new_right)
                set_tab_title(
                    session.tab,
                    titled(
                        config.diff_dirs_tab_title,
                        new_left .. " <-> " .. new_right
                    )
                )
            end,
            on_layout = function()
                M.set_layout()
            end,
        })
    if not session then
        config = config_snapshot
        return
    end
    compare_module.equalize(session, config.panel_width)
    set_tab_title(
        session.tab,
        titled(config.diff_dirs_tab_title, left .. " <-> " .. right)
    )
    views[session.tab] = {
        tab = session.tab,
        compare = session,
        panel = session.panel,
        layout = "left",
        state = { name = "dirs", profile = nil },
    }
    block_diff_tab(session.tab)
    config = config_snapshot
    return session.panel
end

local function focused_view()
    local tab = api.nvim_get_current_tabpage()
    if not api.nvim_tabpage_is_valid(tab) then
        return nil, nil
    end
    local view = views[tab]
    if not view then
        return nil, nil
    end
    return tab, view
end

function M.set_layout(layout)
    local tab, view = focused_view()
    if not view then
        return
    end
    if view.rebuild_panels then
        local target = layout
        if target ~= "left" and target ~= "top" then
            target = view.layout == "top" and "left" or "top"
        end
        if target == view.layout then
            return
        end
        view.layout = target
        view.rebuild_panels()
        local panel = view.panels and view.panels[1]
        M.rebalance(tab, panel and panel.win)
        return view.panels
    end
    local group = window_group(view)
    if not group or not group.panel then
        return
    end
    local target = layout
    if target ~= "left" and target ~= "top" then
        target = view.layout == "top" and "left" or "top"
    end
    if target == view.layout then
        return
    end
    local previous = api.nvim_get_current_win()
    api.nvim_set_current_win(group.panel)
    vim.cmd.wincmd(target == "top" and "K" or "H")
    if api.nvim_win_is_valid(previous) then
        api.nvim_set_current_win(previous)
    end
    view.layout = target
    M.rebalance(tab, group.panel)
    block_window_keys(api.nvim_win_get_buf(group.panel))
end

local function close_panels(view)
    local panels = view.panels or (view.panel and { view.panel } or {})
    for _, panel in ipairs(panels) do
        pcall(panel.close)
    end
    view.panels = nil
    view.panel = nil
end

function M.close()
    local tab, view = focused_view()
    if not view then
        return
    end
    close_panels(view)
    views[tab] = nil
    if api.nvim_tabpage_is_valid(tab) then
        vim.cmd(("tabclose %d"):format(api.nvim_tabpage_get_number(tab)))
    end
end

function M.focus_files()
    local _, view = focused_view()
    local panel = view and primary_panel(view)
    if panel and api.nvim_win_is_valid(panel.win) then
        api.nvim_set_current_win(panel.win)
    end
end

function M.toggle_files()
    local _, view = focused_view()
    if not view then
        return
    end
    if #panel_wins(view) > 0 then
        close_panels(view)
    elseif view.build_panels then
        view.build_panels()
    elseif view.build_panel then
        view.build_panel()
    else
        vim.notify("Diff: panel cannot be reopened", vim.log.levels.WARN)
    end
end

function M.refresh()
    local _, view = focused_view()
    if not view then
        return
    end
    if view.refresh_panel then
        view.refresh_panel()
    end
    if view.state.file then
        pcall(view.show, view.state.file)
    end
end

local function navigate(step)
    local _, view = focused_view()
    local panel = view and primary_panel(view)
    if not panel then
        return
    end
    if not api.nvim_win_is_valid(panel.win) then
        return
    end
    if step > 0 then
        panel.next_entry()
    else
        panel.prev_entry()
    end
end

function M.next()
    navigate(1)
end

function M.prev()
    navigate(-1)
end

local function page(step)
    local _, view = focused_view()
    local panel = view and primary_panel(view)
    if not panel or not panel.set_page then
        return
    end
    panel.set_page((panel.page or 1) + step)
end

function M.next_page()
    page(1)
end

function M.prev_page()
    page(-1)
end

function M.goto_page(target)
    local _, view = focused_view()
    local panel = view and primary_panel(view)
    if not panel or not panel.set_page then
        return
    end
    local number = tonumber(target)
    if not number then
        return
    end
    panel.set_page(number)
end

function M.swap_dirs()
    local _, view = focused_view()
    if not view or not view.compare or view.state.name ~= "dirs" then
        return
    end
    compare_module.swap(view.compare)
end

local SAFE_COMMANDS = {
    w = true,
    write = true,
    diffget = true,
    diffput = true,
    ["do"] = true,
    dp = true,
    diffupdate = true,
    tabnew = true,
    tabedit = true,
    q = true,
    quit = true,
    qa = true,
    qall = true,
    quitall = true,
    wq = true,
    wqall = true,
    x = true,
    exit = true,
    cq = true,
}

function M.redirect_cmdline(line)
    if not is_diffexplorer_tab() then
        return "<CR>"
    end
    local cmd, bang, args =
        tostring(line or ""):match "^%s*(%a+)(!?)%s*(.-)%s*$"
    if not cmd then
        return "<CR>"
    end
    if cmd:match "^Diff" or SAFE_COMMANDS[cmd] then
        return "<CR>"
    end
    local target = config.redirect_commands[cmd]
    if target then
        args = args or ""
        if target:find "^tab help" then
            bang = ""
        end
        return "<C-u>"
            .. target
            .. bang
            .. (args == "" and "" or " " .. args)
            .. "<CR>"
    end
    vim.notify("Diff: command blocked in this tab", vim.log.levels.WARN)
    return "<C-u>"
end

M.setup()

vim.keymap.set("c", "<CR>", function()
    return M.redirect_cmdline(vim.fn.getcmdline())
end, { expr = true, noremap = true })

vim.api.nvim_create_user_command("Diff", function(opts)
    M.open(opts.args)
end, {
    nargs = "?",
    complete = function()
        return vim.tbl_keys(config.profiles)
    end,
})
vim.api.nvim_create_user_command("DiffOpen", function(opts)
    M.open(opts.args)
end, {
    nargs = "?",
    complete = function()
        return vim.tbl_keys(config.profiles)
    end,
})
vim.api.nvim_create_user_command("DiffHistory", function(opts)
    M.file_history(opts.args)
end, { nargs = "?", complete = "file" })
vim.api.nvim_create_user_command("DiffLog", function(opts)
    M.log(opts.args)
end, { nargs = "?", complete = "file" })
vim.api.nvim_create_user_command("DiffMerge", function()
    M.merge()
end, { nargs = 0, bang = true })
vim.api.nvim_create_user_command("DiffFiles", function(opts)
    M.diff_files(opts.args)
end, { nargs = "*", complete = "file" })
vim.api.nvim_create_user_command("DiffDirs", function(opts)
    M.diff_dirs(opts.args)
end, { nargs = "*", complete = "dir" })
vim.api.nvim_create_user_command("DiffToggle", function()
    M.toggle_files()
end, { nargs = 0, bang = true })
vim.api.nvim_create_user_command("DiffClose", function()
    -- The commit view owns its tab, so DiffClose ends whichever session
    -- the current tab belongs to.
    if commit_module.close_current() then
        return
    end
    M.close()
end, { nargs = 0, bang = true })
vim.api.nvim_create_user_command("DiffFocusFiles", function()
    M.focus_files()
end, { nargs = 0, bang = true })
vim.api.nvim_create_user_command("DiffToggleFiles", function()
    M.toggle_files()
end, { nargs = 0, bang = true })
vim.api.nvim_create_user_command("DiffRefresh", function()
    M.refresh()
end, { nargs = 0, bang = true })
vim.api.nvim_create_user_command("DiffNext", function()
    M.next()
end, { nargs = 0 })
vim.api.nvim_create_user_command("DiffPrev", function()
    M.prev()
end, { nargs = 0 })
vim.api.nvim_create_user_command("DiffNextPage", function()
    M.next_page()
end, { nargs = 0 })
vim.api.nvim_create_user_command("DiffPrevPage", function()
    M.prev_page()
end, { nargs = 0 })
vim.api.nvim_create_user_command("DiffGotoPage", function(opts)
    M.goto_page(opts.args)
end, { nargs = 1 })
vim.api.nvim_create_user_command("DiffDirsSwap", function()
    M.swap_dirs()
end, { nargs = 0 })
vim.api.nvim_create_user_command("DiffLayout", function(opts)
    M.set_layout(opts.args)
end, {
    nargs = "?",
    complete = function()
        return { "left", "top" }
    end,
})

vim.keymap.set("n", "<leader>vd", function()
    M.open ""
end, { desc = "Diff Explorer" })

return M
