-- Profile selection ---------------------------------------------------------
-- The active profile is persisted in stdpath("data")/chosen_config so a
-- switch only has to write that file and restart; the next startup reads it.
local profiles = { "default", "minimal" }
local state_file = vim.fn.stdpath "data" .. "/chosen_config"

local function read_saved_profile()
    if vim.fn.filereadable(state_file) ~= 1 then
        return nil
    end
    local saved = vim.fn.readfile(state_file)[1]
    saved = saved and vim.trim(saved) or nil
    if saved and vim.tbl_contains(profiles, saved) then
        return saved
    end
    return nil
end

local saved_profile = read_saved_profile()
local current_profile = saved_profile or "default"
vim.g.nvim_profile = current_profile

local function explorer_backend()
    if current_profile ~= "minimal" then
        return "snacks.explorer"
    end
    local has_dir = vim.fn.filereadable(
        vim.env.VIMRUNTIME .. "/lua/nvim/dir.lua"
    ) == 1
    return has_dir and "nvim.dir built-in (:edit <dir>)" or "netrw (:Explore)"
end

-- Floating window helper ------------------------------------------------------
local function open_float(lines, title, max_width)
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].buftype = "nofile"
    vim.bo[buf].bufhidden = "wipe"
    vim.bo[buf].swapfile = false
    vim.bo[buf].modifiable = false

    local width = 0
    for _, line in ipairs(lines) do
        width = math.max(width, #line)
    end
    width = math.min(math.max(width + 2, 40), max_width, vim.o.columns - 4)
    local height = math.min(#lines, math.max(vim.o.lines - 4, 10))

    local config = {
        relative = "editor",
        width = width,
        height = height,
        row = math.floor((vim.o.lines - height) / 2),
        col = math.floor((vim.o.columns - width) / 2),
        style = "minimal",
        border = "rounded",
        title = title,
        title_pos = "center",
    }
    local ok, win = pcall(vim.api.nvim_open_win, buf, true, config)
    if not ok then
        config.title = nil
        config.title_pos = nil
        win = vim.api.nvim_open_win(buf, true, config)
    end

    local function close()
        if vim.api.nvim_win_is_valid(win) then
            vim.api.nvim_win_close(win, true)
        end
        if vim.api.nvim_buf_is_valid(buf) then
            pcall(vim.api.nvim_buf_delete, buf, { force = true })
        end
    end

    vim.api.nvim_create_autocmd("WinClosed", {
        pattern = tostring(win),
        once = true,
        callback = function()
            if vim.api.nvim_buf_is_valid(buf) then
                pcall(vim.api.nvim_buf_delete, buf, { force = true })
            end
        end,
    })

    return buf, win, close
end

local function close_on_q(buf, close)
    local opts = { buffer = buf, silent = true, noremap = true }
    vim.keymap.set("n", "q", close, opts)
    vim.keymap.set("n", "<Esc>", close, opts)
end

-- ProfileSwitch ---------------------------------------------------------------
local function switch_to(name)
    if not vim.tbl_contains(profiles, name) then
        vim.notify(
            ("Unknown profile '%s'. Available: %s"):format(
                name,
                table.concat(profiles, ", ")
            ),
            vim.log.levels.ERROR
        )
        return
    end
    if name == current_profile then
        vim.notify(
            ("Profile '%s' is already active (no restart)"):format(name),
            vim.log.levels.INFO
        )
        return
    end

    local modified = {}
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.bo[buf].buflisted and vim.bo[buf].modified then
            local buf_name = vim.api.nvim_buf_get_name(buf)
            modified[#modified + 1] = buf_name ~= "" and buf_name or "[No Name]"
        end
    end
    if #modified > 0 then
        local msg = "Unsaved changes in:\n"
            .. table.concat(modified, "\n")
            .. ("\nSwitch to profile '%s' and restart anyway?"):format(name)
        if vim.fn.confirm(msg, "&Yes\n&No", 2) ~= 1 then
            vim.notify("Profile switch cancelled", vim.log.levels.WARN)
            return
        end
    end

    local ok, err = pcall(vim.fn.writefile, { name }, state_file)
    if not ok then
        vim.notify(
            ("Failed to save profile '%s': %s"):format(name, tostring(err)),
            vim.log.levels.ERROR
        )
        return
    end

    vim.notify(
        ("Switching to profile '%s'. Restarting..."):format(name),
        vim.log.levels.INFO
    )
    if vim.fn.exists ":restart" == 2 then
        vim.schedule(function()
            vim.cmd "restart"
        end)
    else
        vim.notify(
            ("Profile '%s' saved. Restart Neovim manually to apply it"):format(
                name
            ),
            vim.log.levels.WARN
        )
    end
end

local function open_profile_picker()
    local lines = { "Select a profile:", "" }
    local first_item_line = #lines + 1
    for _, name in ipairs(profiles) do
        local marker = name == current_profile and "* " or "  "
        local suffix = name == current_profile and "  (current)" or ""
        lines[#lines + 1] = marker .. name .. suffix
    end
    lines[#lines + 1] = ""
    lines[#lines + 1] = "j/k move   Enter switch & restart   q/Esc cancel"

    local buf, _, close = open_float(lines, " ProfileSwitch ", 60)
    close_on_q(buf, close)

    local current_line = first_item_line
    for i, name in ipairs(profiles) do
        if name == current_profile then
            current_line = first_item_line + i - 1
        end
    end
    vim.api.nvim_win_set_cursor(0, { current_line, 0 })

    vim.keymap.set("n", "<CR>", function()
        local row = vim.api.nvim_win_get_cursor(0)[1]
        local index = row - first_item_line + 1
        local name = profiles[index]
        close()
        if name then
            switch_to(name)
        end
    end, { buffer = buf, silent = true, noremap = true })
end

vim.api.nvim_create_user_command("ProfileSwitch", function(opts)
    local arg = vim.trim(opts.args or "")
    if arg == "" then
        open_profile_picker()
    else
        switch_to(arg)
    end
end, {
    nargs = "?",
    desc = "Switch Neovim profile (default/minimal) and restart",
    complete = function(arglead)
        return vim.tbl_filter(function(name)
            return name:sub(1, #arglead) == arglead
        end, profiles)
    end,
})

-- ProfileInfo -----------------------------------------------------------------
local function profile_info_lines()
    local lines = {}
    local function add(line)
        lines[#lines + 1] = line
    end

    add("Profile:       " .. current_profile)
    add("Neovim:        NVIM v" .. tostring(vim.version()))
    add("Config dir:    " .. vim.fn.stdpath "config")
    add(
        "State file:    "
            .. state_file
            .. " ("
            .. (saved_profile or "none, using default fallback")
            .. ")"
    )
    add("Colorscheme:   " .. (vim.g.colors_name or "-"))
    add("Explorer:      " .. explorer_backend())
    add(
        "Restart cmd:   "
            .. (
                vim.fn.exists ":restart" == 2 and ":restart available"
                or "not available, restart manually"
            )
    )
    add ""

    local packs = {}
    if vim.pack and vim.pack.get then
        packs = vim.pack.get(nil, { info = false })
    end
    local active = {}
    for _, entry in ipairs(packs) do
        if entry.active then
            active[#active + 1] = entry
        end
    end
    table.sort(active, function(a, b)
        local an = a.spec and a.spec.name or a.path
        local bn = b.spec and b.spec.name or b.path
        return an < bn
    end)
    add(("Plugins active (%d) / managed (%d)"):format(#active, #packs))
    if #active == 0 then
        add "  (none)"
    end
    for _, entry in ipairs(active) do
        local name = entry.spec and entry.spec.name or entry.path
        local rev = (entry.rev or ""):sub(1, 7)
        add(("  - %s  %s"):format(name, rev))
    end
    add ""

    local modes = { "n", "i", "v", "x", "o", "t" }
    local counts = {}
    for _, mode in ipairs(modes) do
        counts[#counts + 1] = mode .. "=" .. #vim.api.nvim_get_keymap(mode)
    end
    local cur = vim.api.nvim_get_current_buf()
    add(
        "Keymaps global:          "
            .. table.concat(counts, "  ")
            .. "   buffer-local(n)="
            .. #vim.api.nvim_buf_get_keymap(cur, "n")
    )

    local leader = vim.g.mapleader or "\\"
    local leader_maps = {}
    for _, map in ipairs(vim.api.nvim_get_keymap "n") do
        if map.lhs:sub(1, #leader) == leader then
            local lhs = "<leader>" .. map.lhs:sub(#leader + 1)
            local rhs = map.desc or map.rhs or "<Lua callback>"
            leader_maps[#leader_maps + 1] = ("  %s  %s"):format(lhs, rhs)
        end
    end
    table.sort(leader_maps)
    add(("Leader keymaps (normal, %d):"):format(#leader_maps))
    for _, line in ipairs(leader_maps) do
        add(line)
    end
    add ""
    add "q/Esc close"
    return lines
end

vim.api.nvim_create_user_command("ProfileInfo", function()
    local buf, _, close = open_float(profile_info_lines(), " ProfileInfo ", 120)
    close_on_q(buf, close)
end, { desc = "Show information about the active profile" })

-- Load the saved (or fallback) profile ---------------------------------------
if not saved_profile then
    vim.notify(
        "No profile saved, using 'default'. Use :ProfileSwitch to change.",
        vim.log.levels.WARN
    )
end
require(current_profile)
-- }}}

-- Set Neovim as Git editor if nvr is available ---------------------------- {{{
if vim.fn.has "nvim" == 1 and vim.fn.executable "nvr" == 1 then
    vim.env.GIT_EDITOR = "nvr -cc split --remote-wait +'set bufhidden=wipe'"
end
-- }}}
