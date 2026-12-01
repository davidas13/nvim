local api = vim.api
local glyphs = require "default.plugin.diff.glyphs"

local M = {}

glyphs.set_highlights()

local HEADER_NS = api.nvim_create_namespace "diff_sticky"
local LOG_NS = api.nvim_create_namespace "diff_log"

local function make_glyphs(style, indent)
    local glyph = glyphs.get(style)
    local branch = math.max(1, indent.branch or 2)
    local vertical = math.max(1, indent.vertical or 3)
    local line = string.rep(glyph.dash, branch)
    return {
        branch = glyph.branch .. line .. " ",
        last = glyph.last .. line .. " ",
        vertical = glyph.vertical .. string.rep(" ", vertical),
        blank = string.rep(" ", vertical + 1),
    }
end

local function char_width(byte)
    if byte < 0x80 then
        return 1
    elseif byte < 0xE0 then
        return 2
    elseif byte < 0xF0 then
        return 3
    end
    return 4
end

local function apply_spans(buf, row, spans)
    for _, span in ipairs(spans or {}) do
        if span.hl then
            api.nvim_buf_add_highlight(
                buf,
                LOG_NS,
                span.hl,
                row,
                span.start,
                span.stop
            )
        end
    end
end

local function highlight_graph(buf, row, graph, style)
    local start_col
    local current
    local prev_end = 0
    local pos = 1
    while pos <= #graph do
        local width = char_width(graph:byte(pos))
        local char = graph:sub(pos, pos + width - 1)
        local group = glyphs.hl_for(char, style or "unicode")
        local char_start = pos - 1
        local char_end = char_start + width
        if group ~= current then
            if start_col and current then
                api.nvim_buf_add_highlight(
                    buf,
                    LOG_NS,
                    current,
                    row,
                    start_col,
                    prev_end
                )
            end
            start_col = group and char_start or nil
            current = group
        end
        prev_end = char_end
        pos = pos + width
    end
    if start_col and current then
        api.nvim_buf_add_highlight(
            buf,
            LOG_NS,
            current,
            row,
            start_col,
            prev_end
        )
    end
end

local function build_tree(entries, cwd)
    local root = { dirs = {}, files = {} }
    for _, entry in ipairs(entries) do
        local rel = entry.rel or vim.fs.relpath(cwd, entry.file) or entry.file
        local parts = vim.split(rel, "/", { plain = true })
        local node = root
        for i = 1, #parts - 1 do
            local name = parts[i]
            node.dirs[name] = node.dirs[name]
                or { dirs = {}, files = {}, open = true, name = name }
            node = node.dirs[name]
        end
        node.files[parts[#parts]] = entry
    end
    return root
end

local function flatten(node, prefix, glyphs, out, ancestors, rel_prefix)
    ancestors = ancestors or {}
    rel_prefix = rel_prefix or ""
    local children = {}
    for name, child in pairs(node.dirs) do
        table.insert(children, { name = name, kind = "dir", node = child })
    end
    for name, entry in pairs(node.files) do
        table.insert(children, { name = name, kind = "file", entry = entry })
    end
    table.sort(children, function(a, b)
        if a.kind ~= b.kind then
            return a.kind == "dir"
        end
        return a.name < b.name
    end)

    for i, child in ipairs(children) do
        local is_last = i == #children
        local connector = is_last and glyphs.last or glyphs.branch
        local rel = rel_prefix == "" and child.name
            or rel_prefix .. "/" .. child.name
        if child.kind == "dir" then
            local label = prefix .. connector .. child.name .. "/"
            table.insert(out, {
                kind = "dir",
                node = child.node,
                label = label,
                rel = rel,
                ancestors = ancestors,
            })
            if child.node.open then
                local child_prefix = prefix
                    .. (is_last and glyphs.blank or glyphs.vertical)
                local child_ancestors = vim.list_extend({}, ancestors)
                table.insert(child_ancestors, label)
                flatten(
                    child.node,
                    child_prefix,
                    glyphs,
                    out,
                    child_ancestors,
                    rel
                )
            end
        else
            table.insert(out, {
                kind = "file",
                file = child.entry.file,
                entry = child.entry,
                label = prefix
                    .. connector
                    .. child.entry.status
                    .. "  "
                    .. child.name,
                rel = rel,
                ancestors = ancestors,
            })
        end
    end
end

function M.create(entries, on_select, on_cycle, opts)
    opts = opts or {}
    vim.cmd(opts.split or "topleft vsplit")
    local win = api.nvim_get_current_win()
    local buf = api.nvim_create_buf(false, true)
    api.nvim_win_set_buf(win, buf)
    vim.wo[win].winfixbuf = true
    vim.wo[win].diff = false
    vim.wo[win].scrollbind = false
    vim.wo[win].cursorbind = false
    if opts.hide_decorations then
        vim.wo[win].number = false
        vim.wo[win].relativenumber = false
        vim.wo[win].list = false
        vim.wo[win].wrap = false
        vim.wo[win].linebreak = false
        vim.wo[win].breakindent = false
    end
    api.nvim_win_set_width(win, opts.width or 40)
    vim.bo[buf].bufhidden = "wipe"
    vim.bo[buf].modifiable = false
    vim.bo[buf].readonly = true

    local panel = {
        win = win,
        buf = buf,
        entries = {},
        all_items = {},
        view_items = {},
        header_count = 0,
        tree = nil,
        autocmd = nil,
        tooltip_win = nil,
        style = opts.listing_style or "list",
        tree_style = opts.tree_style or "unicode",
        tree_indent = vim.tbl_deep_extend(
            "force",
            { branch = 2, vertical = 3 },
            opts.tree_indent or {}
        ),
        cwd = opts.cwd or vim.fn.getcwd(),
        empty_label = opts.empty_label or "No changed files",
        page_size = opts.page_size or 100,
        page = 1,
        page_count = 1,
        stream = opts.stream or false,
        smooth = opts.smooth or opts.viewport_window or false,
        offset = 1,
        has_more = opts.has_more or false,
        fetch_more = opts.fetch_more,
        chunk_size = opts.chunk_size or 100,
        window_size = opts.window_size or 0,
        viewport_window = opts.viewport_window or false,
        total_rows = opts.total_rows or 0,
        adjusting = false,
        ensuring = false,
        loading = false,
        cache_first_row = 0,
        cache_entries = {},
        prefetch = opts.prefetch,
        prefetching = false,
        prefetch_start = 0,
        prefetch_end = 0,
        fetch_generation = 0,
        row_step = opts.row_step or 0,
    }

    local function item_row(row)
        return row - panel.header_count
    end

    local function row_for_item(row)
        return row + panel.header_count
    end

    local function select_item(item)
        if not item then
            return
        end
        if item.kind == "dir" then
            if opts.on_dir then
                opts.on_dir(item)
            end
            return
        end
        if item.entry and item.entry.kind == "graph" then
            return
        end
        if on_select then
            on_select(item.file, item.entry)
        end
    end

    local function close_tooltip()
        if panel.tooltip_win and api.nvim_win_is_valid(panel.tooltip_win) then
            api.nvim_win_close(panel.tooltip_win, true)
        end
        panel.tooltip_win = nil
    end

    local function show_path_tooltip()
        if not api.nvim_win_is_valid(win) then
            return
        end
        local row = api.nvim_win_get_cursor(win)[1]
        local item = panel.view_items[item_row(row)]
        if not item or not item.rel then
            return
        end
        close_tooltip()
        local lines = item.entry and item.entry.tooltip or { item.rel }
        if not lines or #lines == 0 then
            return
        end
        local width = 1
        for _, line in ipairs(lines) do
            width = math.max(width, #line)
        end
        local tip_buf = api.nvim_create_buf(false, true)
        api.nvim_buf_set_lines(tip_buf, 0, -1, false, lines)
        vim.bo[tip_buf].bufhidden = "wipe"
        vim.bo[tip_buf].modifiable = false
        panel.tooltip_win = api.nvim_open_win(tip_buf, false, {
            relative = "cursor",
            row = 1,
            col = 0,
            width = width,
            height = #lines,
            border = "rounded",
            focusable = false,
            style = "minimal",
        })
    end

    local function render_page()
        local all = panel.all_items
        if panel.stream then
            panel.view_items = all
            vim.wo[win].winbar = (" Stream | %d loaded | root: %s"):format(
                #all,
                vim.fn.fnamemodify(panel.cwd, ":~:.")
            )
        elseif panel.page_size > 0 then
            panel.page_count = math.max(1, math.ceil(#all / panel.page_size))
            panel.page = math.min(math.max(1, panel.page), panel.page_count)
            local start = (panel.page - 1) * panel.page_size + 1
            local finish = math.min(start + panel.page_size - 1, #all)
            panel.view_items = {}
            for i = start, finish do
                table.insert(panel.view_items, all[i])
            end
            vim.wo[win].winbar = (" Page %d/%d (%d per page) | root: %s"):format(
                panel.page,
                panel.page_count,
                panel.page_size,
                vim.fn.fnamemodify(panel.cwd, ":~:.")
            )
        else
            panel.page_count = 1
            panel.page = 1
            panel.view_items = all
            vim.wo[win].winbar = ""
        end

        local header_labels = {}
        local first = panel.view_items[1]
        if
            panel.style == "tree"
            and panel.page_size > 0
            and first
            and first.ancestors
            and #first.ancestors > 0
        then
            header_labels = first.ancestors
        end
        panel.header_count = #header_labels

        local lines = {}
        for _, label in ipairs(header_labels) do
            table.insert(lines, label)
        end
        for _, item in ipairs(panel.view_items) do
            table.insert(lines, item.label)
        end
        if #lines == 0 then
            table.insert(lines, panel.empty_label)
        elseif panel.stream and panel.has_more and not panel.smooth then
            table.insert(lines, "-- More --")
        end
        vim.bo[buf].modifiable = true
        vim.bo[buf].readonly = false
        api.nvim_buf_set_lines(buf, 0, -1, false, lines)
        vim.bo[buf].readonly = true
        vim.bo[buf].modifiable = false

        api.nvim_buf_clear_namespace(buf, HEADER_NS, 0, -1)
        api.nvim_buf_clear_namespace(buf, LOG_NS, 0, -1)
        for index, label in ipairs(header_labels) do
            api.nvim_buf_set_extmark(buf, HEADER_NS, index - 1, 0, {
                end_col = #label,
                hl_group = "Comment",
            })
        end
        if
            panel.stream
            and panel.has_more
            and #lines > 0
            and not panel.smooth
        then
            api.nvim_buf_set_extmark(buf, HEADER_NS, #lines - 1, 0, {
                end_col = #lines[#lines],
                hl_group = "Comment",
            })
        end
        for index, item in ipairs(panel.view_items) do
            local row = row_for_item(index) - 1
            if item.highlights then
                apply_spans(buf, row, item.highlights)
            elseif item.graph and item.graph ~= "" then
                highlight_graph(buf, row, item.graph, item.graph_style)
            end
        end
    end

    local render_rows
    local shift_window
    local ensure_visible

    local function make_item(entry)
        return {
            kind = "file",
            file = entry.file,
            entry = entry,
            rel = entry.rel
                or vim.fs.relpath(panel.cwd, entry.file)
                or entry.file,
            label = entry.label or entry.status .. "  " .. vim.fn.fnamemodify(
                entry.file,
                ":~:."
            ),
            graph = entry.graph,
            graph_style = entry.graph_style,
            highlights = entry.highlights,
        }
    end

    local function stream_row_step()
        if panel.row_step > 0 then
            return panel.row_step
        end
        return math.max(10, api.nvim_win_get_height(win))
    end

    local function load_more()
        if panel.smooth then
            shift_window(stream_row_step())
            return true
        end
        if not panel.stream or panel.loading or not panel.has_more then
            return false
        end
        if not panel.fetch_more then
            return false
        end
        panel.loading = true
        local row = api.nvim_win_get_cursor(win)[1]
        local entries, more =
            panel.fetch_more(panel.offset + #panel.all_items, panel.chunk_size)
        for _, entry in ipairs(entries or {}) do
            table.insert(panel.all_items, make_item(entry))
        end
        panel.has_more = more and true or false
        local keep = window_keep()
        local trimmed = 0
        while keep > 0 and #panel.all_items > keep do
            table.remove(panel.all_items, 1)
            panel.offset = panel.offset + 1
            trimmed = trimmed + 1
        end
        render_page()
        if api.nvim_win_is_valid(win) then
            api.nvim_win_set_cursor(
                win,
                { math.max(panel.header_count + 1, row - trimmed), 0 }
            )
        end
        panel.loading = false
    end

    local function win_height()
        if not api.nvim_win_is_valid(win) then
            return math.max(10, math.floor(vim.o.lines / 2))
        end
        return math.max(10, api.nvim_win_get_height(win))
    end

    local function window_metrics()
        local height = win_height()
        return math.max(1, height), math.max(1, height), math.max(1, height)
    end

    local function replace_stream_lines(start, finish, labels)
        vim.bo[buf].modifiable = true
        vim.bo[buf].readonly = false
        api.nvim_buf_set_lines(buf, start, finish, false, labels)
        vim.bo[buf].readonly = true
        vim.bo[buf].modifiable = false
    end

    local function highlight_stream_row(index)
        local item = panel.all_items[index]
        if not item then
            return
        end
        local row = index - 1
        if item.highlights then
            apply_spans(buf, row, item.highlights)
        elseif item.graph and item.graph ~= "" then
            highlight_graph(buf, row, item.graph, item.graph_style)
        end
    end

    local function set_cursor(row)
        if not api.nvim_win_is_valid(win) then
            return
        end
        panel.adjusting = true
        api.nvim_win_set_cursor(win, {
            math.max(
                panel.header_count + 1,
                math.min(row, panel.header_count + #panel.all_items)
            ),
            0,
        })
        panel.adjusting = false
    end

    local function row_step()
        if panel.row_step > 0 then
            return panel.row_step
        end
        return math.max(10, win_height())
    end

    local function window_span()
        return math.max(
            200,
            row_step() * 4,
            panel.chunk_size * 2,
            win_height() * 4
        )
    end

    local function start_prefetch(cache_start, span)
        if not panel.prefetch then
            return false
        end
        local last = cache_start + span - 1
        if
            panel.prefetching
            and cache_start >= panel.prefetch_start
            and last <= panel.prefetch_end
        then
            return false
        end
        panel.fetch_generation = panel.fetch_generation + 1
        local generation = panel.fetch_generation
        panel.prefetching = true
        panel.prefetch_start = cache_start
        panel.prefetch_end = last
        panel.prefetch(cache_start, span, function(entries, err)
            if generation ~= panel.fetch_generation then
                return
            end
            panel.prefetching = false
            if err or not entries or #entries == 0 then
                return
            end
            panel.cache_first_row = cache_start
            panel.cache_entries = entries
            render_rows(panel.offset)
        end)
        return true
    end

    local function ensure_cache(start_row, count)
        if not panel.fetch_more then
            return false
        end
        local last = start_row + count - 1
        local cache_last = panel.cache_first_row + #panel.cache_entries - 1
        if
            panel.cache_first_row > 0
            and start_row >= panel.cache_first_row
            and last <= cache_last
        then
            return true
        end
        local span = math.max(window_span(), count)
        local cache_start =
            math.max(1, start_row - math.floor((span - count) / 2))
        if
            panel.total_rows > 0
            and cache_start + span - 1 > panel.total_rows
        then
            cache_start = math.max(1, panel.total_rows - span + 1)
        end
        if start_row + count - 1 > cache_start + span - 1 then
            cache_start = start_row
        end

        if panel.cache_first_row > 0 and panel.prefetch then
            if start_prefetch(cache_start, span) then
                return false
            end
            if panel.prefetching then
                return false
            end
        end

        local entries = panel.fetch_more(cache_start, span)
        panel.cache_first_row = cache_start
        panel.cache_entries = entries or {}
        return true
    end

    local function cursor_global_row()
        if not api.nvim_win_is_valid(win) then
            return panel.offset
        end
        return panel.offset + api.nvim_win_get_cursor(win)[1] - 1
    end

    render_rows = function(start_row)
        if not panel.stream or not panel.smooth or not panel.fetch_more then
            return false
        end
        if #panel.all_items == 0 then
            return false
        end
        if start_row < 1 then
            start_row = 1
        end
        local keep = math.max(math.max(30, win_height() * 3), row_step() * 3)
        if panel.total_rows > 0 then
            keep = math.min(keep, panel.total_rows)
            if start_row + keep - 1 > panel.total_rows then
                start_row = math.max(1, panel.total_rows - keep + 1)
            end
        end
        if not ensure_cache(start_row, keep) then
            return false
        end
        local wanted_global = cursor_global_row()
        local labels = {}
        local items = {}
        for index = 1, keep do
            local entry =
                panel.cache_entries[start_row - panel.cache_first_row + index]
            if not entry then
                break
            end
            items[#items + 1] = make_item(entry)
            labels[#labels + 1] = entry.label or ""
        end
        if #items == 0 then
            return false
        end
        panel.all_items = items
        panel.view_items = items
        panel.offset = start_row
        panel.has_more = panel.total_rows > 0
            and start_row + #items - 1 < panel.total_rows
        render_page()
        local row = wanted_global - start_row + 1
        if row >= 1 and row <= #items then
            set_cursor(row_for_item(row))
        else
            set_cursor(row_for_item(1))
        end
        return true
    end

    shift_window = function(delta)
        if not panel.stream or not panel.smooth or #panel.all_items == 0 then
            return false
        end
        return render_rows(panel.offset + delta)
    end

    ensure_visible = function()
        if not panel.stream or not panel.smooth then
            return
        end
        if not api.nvim_win_is_valid(win) or #panel.all_items == 0 then
            return
        end
        if panel.ensuring then
            return
        end
        panel.ensuring = true
        local margin = win_height()
        local keep = #panel.all_items
        local cursor_row = api.nvim_win_get_cursor(win)[1]
        local cursor_global = panel.offset + cursor_row - 1
        local start = panel.offset
        if cursor_global - start < margin then
            start = cursor_global - margin
        elseif start + keep - 1 - cursor_global < margin then
            start = cursor_global - keep + margin + 1
        end
        if start ~= panel.offset then
            render_rows(start)
        end
        panel.ensuring = false
    end

    local function window_keep()
        if panel.smooth and api.nvim_win_is_valid(win) then
            return win_height()
        end
        if panel.viewport_window and api.nvim_win_is_valid(win) then
            return math.max(10, api.nvim_win_get_height(win) + 4)
        end
        return panel.window_size
    end

    local function clamp_cursor(row)
        if not api.nvim_win_is_valid(win) then
            return
        end
        local last = panel.header_count + #panel.view_items
        api.nvim_win_set_cursor(
            win,
            { math.max(panel.header_count + 1, math.min(row, last)), 0 }
        )
    end

    local function load_prev()
        if panel.smooth then
            shift_window(-stream_row_step())
            return true
        end
        if not panel.stream or panel.loading or panel.offset <= 1 then
            return false
        end
        if not panel.fetch_more then
            return false
        end
        panel.loading = true
        local row = api.nvim_win_get_cursor(win)[1]
        local wanted = math.min(panel.chunk_size, panel.offset - 1)
        local first_row = panel.offset - wanted
        local entries = panel.fetch_more(first_row, wanted)
        local previous = {}
        for _, entry in ipairs(entries or {}) do
            table.insert(previous, make_item(entry))
        end
        panel.all_items = vim.list_extend(previous, panel.all_items)
        panel.offset = first_row
        local keep = window_keep()
        local trimmed = 0
        while keep > 0 and #panel.all_items > keep do
            table.remove(panel.all_items)
            trimmed = trimmed + 1
        end
        render_page()
        clamp_cursor(row + #previous)
        panel.loading = false
        return true
    end

    local function go_top()
        if not panel.stream or panel.loading then
            return
        end
        if panel.smooth then
            render_rows(1)
            return
        end
        if panel.offset == 1 then
            if api.nvim_win_is_valid(win) then
                api.nvim_win_set_cursor(win, { row_for_item(1), 0 })
            end
            return
        end
        if not panel.fetch_more then
            return
        end
        local wanted = panel.chunk_size
        if panel.total_rows > 0 then
            wanted = math.min(wanted, panel.total_rows)
        end
        panel.loading = true
        local entries, more = panel.fetch_more(1, wanted)
        panel.all_items = {}
        for _, entry in ipairs(entries or {}) do
            table.insert(panel.all_items, make_item(entry))
        end
        panel.offset = 1
        panel.has_more = more and true or false
        render_page()
        if api.nvim_win_is_valid(win) then
            api.nvim_win_set_cursor(win, { row_for_item(1), 0 })
        end
        panel.loading = false
    end

    local function go_bottom()
        if not panel.stream or panel.loading then
            return
        end
        if panel.smooth then
            if panel.total_rows > 0 then
                render_rows(panel.total_rows)
                if api.nvim_win_is_valid(win) then
                    api.nvim_win_set_cursor(
                        win,
                        { row_for_item(#panel.all_items), 0 }
                    )
                end
            end
            return
        end
        if not panel.fetch_more then
            return
        end
        local _, _, batch = window_metrics()
        if panel.batch_rows > 0 then
            batch = panel.batch_rows
        end
        local total = panel.total_rows
        if total <= 0 then
            while panel.has_more and append_stream(batch) do
            end
            if api.nvim_win_is_valid(win) then
                api.nvim_win_set_cursor(
                    win,
                    { row_for_item(#panel.all_items), 0 }
                )
            end
            return
        end
        local wanted = math.min(batch, total)
        local first_row = total - wanted + 1
        panel.loading = true
        local entries = panel.fetch_more(first_row, wanted)
        panel.all_items = {}
        for _, entry in ipairs(entries or {}) do
            table.insert(panel.all_items, make_item(entry))
        end
        panel.offset = first_row
        panel.has_more = first_row + #panel.all_items - 1 < total
        render_page()
        if api.nvim_win_is_valid(win) then
            api.nvim_win_set_cursor(win, { row_for_item(#panel.all_items), 0 })
        end
        panel.loading = false
    end

    local function refresh(new_entries, has_more)
        local reuse_tree = panel.style == "tree"
            and panel.tree
            and new_entries == panel.entries
        panel.entries = new_entries or {}
        panel.all_items = {}
        if panel.style == "tree" then
            if not reuse_tree then
                panel.tree = build_tree(panel.entries, panel.cwd)
            end
            flatten(
                panel.tree,
                "",
                make_glyphs(panel.tree_style, panel.tree_indent),
                panel.all_items,
                {},
                ""
            )
        else
            for _, entry in ipairs(panel.entries) do
                table.insert(panel.all_items, make_item(entry))
            end
        end
        if panel.stream then
            panel.offset = 1
            panel.has_more = has_more and true or false
            panel.cache_first_row = 1
            panel.cache_entries = new_entries or {}
        end
        render_page()
    end

    local function set_page(page, suppress_select)
        if panel.stream then
            if page > panel.page then
                load_more()
            elseif page < panel.page then
                load_prev()
            end
            return
        end
        if panel.page_size <= 0 then
            return
        end
        panel.page = math.min(math.max(1, page), panel.page_count)
        render_page()
        if api.nvim_win_is_valid(win) then
            api.nvim_win_set_cursor(win, { row_for_item(1), 0 })
        end
        if not suppress_select then
            for _, item in ipairs(panel.view_items) do
                if item.kind == "file" then
                    select_item(item)
                    break
                end
            end
        end
    end

    local function global_index()
        if not api.nvim_win_is_valid(win) then
            return 1
        end
        local row = api.nvim_win_get_cursor(win)[1]
        if panel.stream then
            return panel.offset + item_row(row) - 1
        end
        if panel.page_size <= 0 then
            return row
        end
        return (panel.page - 1) * panel.page_size + item_row(row)
    end

    local function select_global(index)
        local total = #panel.all_items
        if total == 0 then
            return
        end
        index = ((index - 1) % total) + 1
        if panel.stream then
            while
                index > panel.offset + #panel.all_items - 1
                and panel.has_more
                and load_more()
            do
            end
            while index < panel.offset and panel.offset > 1 and load_prev() do
            end
            index = math.max(
                panel.offset,
                math.min(index, panel.offset + #panel.all_items - 1)
            )
        end
        local local_index = index - panel.offset + 1
        local item = panel.all_items[local_index]
        if panel.stream then
            if api.nvim_win_is_valid(win) then
                api.nvim_win_set_cursor(win, { row_for_item(local_index), 0 })
            end
            select_item(item)
            return
        end
        local target_page, row
        if panel.page_size <= 0 then
            target_page, row = 1, index
        else
            target_page = math.floor((index - 1) / panel.page_size) + 1
            row = ((index - 1) % panel.page_size) + 1
        end
        if target_page ~= panel.page then
            set_page(target_page, true)
        end
        if api.nvim_win_is_valid(win) then
            api.nvim_win_set_cursor(win, { row_for_item(row), 0 })
        end
        select_item(item)
    end

    local function step_file(step)
        if #panel.all_items == 0 then
            return
        end
        local index = global_index()
        if panel.stream then
            local target = index + step
            if target < 1 then
                target = 1
            end
            if panel.total_rows > 0 and target > panel.total_rows then
                target = panel.total_rows
            end
            for _ = 1, 4 do
                local changed = false
                while
                    target > panel.offset + #panel.all_items - 1
                    and panel.has_more
                    and load_more()
                do
                    changed = true
                end
                while
                    target < panel.offset
                    and panel.offset > 1
                    and load_prev()
                do
                    changed = true
                end
                if
                    target <= panel.offset + #panel.all_items - 1
                    and target >= panel.offset
                then
                    select_global(target)
                    return
                end
                if not changed then
                    break
                end
            end
            select_global(target)
            return
        end
        if panel.stream and step > 0 then
            local last = panel.offset + #panel.all_items - 1
            if index >= last then
                load_more()
            end
        end
        local total = #panel.all_items
        for offset = 1, total do
            local candidate = ((index + step * offset - 1) % total) + 1
            if panel.all_items[candidate].kind == "file" then
                select_global(candidate)
                return
            end
        end
    end

    refresh(entries, panel.has_more)

    panel.autocmd = api.nvim_create_autocmd({
        "CursorMoved",
        "WinScrolled",
        "BufLeave",
        "WinLeave",
    }, {
        buffer = buf,
        callback = function(ev)
            close_tooltip()
            if ev.event ~= "CursorMoved" and ev.event ~= "WinScrolled" then
                return
            end

            if not api.nvim_win_is_valid(win) then
                return
            end
            local row = api.nvim_win_get_cursor(win)[1]
            select_item(panel.view_items[item_row(row)])
            if panel.stream and panel.smooth and not panel.adjusting then
                ensure_visible()
            end
        end,
    })

    api.nvim_buf_set_keymap(buf, "n", "K", "", {
        callback = show_path_tooltip,
        desc = "Show focused path",
    })

    if opts.on_layout then
        api.nvim_buf_set_keymap(buf, "n", "L", "", {
            callback = function()
                opts.on_layout()
                if panel.stream and panel.smooth then
                    ensure_visible()
                end
            end,
            desc = "Toggle Diff layout",
        })
    end

    if on_cycle then
        api.nvim_buf_set_keymap(buf, "n", "<Tab>", "", {
            callback = on_cycle,
            desc = "Cycle diff profile",
        })
    end

    if panel.style == "tree" then
        api.nvim_buf_set_keymap(buf, "n", "<CR>", "", {
            callback = function()
                if not api.nvim_win_is_valid(win) then
                    return
                end
                local row = api.nvim_win_get_cursor(win)[1]
                local item = panel.view_items[item_row(row)]
                if item and item.kind == "dir" then
                    item.node.open = not item.node.open
                    refresh(panel.entries)
                    panel.page = 1
                    render_page()
                end
            end,
            desc = "Toggle folder",
        })
    end

    if opts.on_swap then
        api.nvim_buf_set_keymap(buf, "n", "s", "", {
            callback = opts.on_swap,
            desc = "Swap compared directories",
        })
    end

    api.nvim_buf_set_keymap(buf, "n", "]p", "", {
        callback = function()
            set_page(panel.page + 1)
        end,
        desc = "Next page",
    })
    api.nvim_buf_set_keymap(buf, "n", "[p", "", {
        callback = function()
            set_page(panel.page - 1)
        end,
        desc = "Previous page",
    })

    api.nvim_buf_set_keymap(buf, "n", "N", "", {
        callback = function()
            set_page(panel.page + 1)
        end,
        desc = "Next page",
    })
    api.nvim_buf_set_keymap(buf, "n", "P", "", {
        callback = function()
            set_page(panel.page - 1)
        end,
        desc = "Previous page",
    })
    api.nvim_buf_set_keymap(buf, "n", "n", "", {
        callback = function()
            panel.next_entry()
        end,
        desc = "Next diff",
    })
    api.nvim_buf_set_keymap(buf, "n", "p", "", {
        callback = function()
            panel.prev_entry()
        end,
        desc = "Previous diff",
    })

    api.nvim_buf_set_keymap(buf, "n", "gg", "", {
        callback = go_top,
        desc = "Return to the newest commit",
    })

    api.nvim_buf_set_keymap(buf, "n", "G", "", {
        callback = go_bottom,
        desc = "Jump to the oldest loaded commit",
    })

    panel.ensure_visible = ensure_visible
    panel.go_bottom = go_bottom
    panel.go_top = go_top

    function panel.refresh(new_entries, has_more)
        refresh(new_entries, has_more)
    end

    function panel.set_context(new_entries, cwd)
        panel.cwd = cwd or panel.cwd
        panel.tree = nil
        refresh(new_entries)
        panel.page = 1
        render_page()
    end

    function panel.set_page(page)
        set_page(page)
    end

    function panel.select_index(row)
        if not api.nvim_win_is_valid(win) then
            return
        end
        if row < 1 or row > #panel.view_items then
            return
        end
        api.nvim_win_set_cursor(win, { row_for_item(row), 0 })
        select_item(panel.view_items[row])
    end

    function panel.next_entry()
        step_file(1)
    end

    function panel.prev_entry()
        step_file(-1)
    end

    function panel.close()
        close_tooltip()
        if panel.autocmd then
            api.nvim_del_autocmd(panel.autocmd)
            panel.autocmd = nil
        end
        if api.nvim_win_is_valid(win) then
            api.nvim_win_close(win, true)
        end
    end

    return panel
end

return M
