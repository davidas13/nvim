-- Wiring for the vcssigns backends: one user command and buffer-local maps.
-- The VCS is detected when a buffer attaches, not when this module loads.

local blame = require "default.plugin.vcssigns.blame"
local signs = require "default.plugin.vcssigns.signs"
local word = require "default.plugin.vcssigns.word"

local M = {}

local backends = {
    git = require "default.plugin.vcssigns.git",
    hg = require "default.plugin.vcssigns.hg",
    jj = require "default.plugin.vcssigns.jj",
}

-- jj working copies usually carry a colocated git directory, so jj wins.
local markers = { { ".jj", "jj" }, { ".hg", "hg" }, { ".git", "git" } }

local attached = {}
local on_attach_callback

--- @param bufnr integer
--- @return table? backend
--- @return string? name
function M.state(bufnr)
    local state = attached[bufnr]
    if state then
        return state.backend, state.name
    end
    local path = vim.api.nvim_buf_get_name(bufnr)
    if path == "" then
        return
    end
    -- Directory listings and other non-file buffers can have names inside
    -- a repository. They have no file lines to sign, blame, or stage.
    if vim.bo[bufnr].buftype ~= "" or vim.fn.isdirectory(path) == 1 then
        return
    end
    local dir = vim.fs.dirname(path)
    for _, marker in ipairs(markers) do
        if vim.fs.root(dir, marker[1]) then
            return backends[marker[2]], marker[2]
        end
    end
end

local function attach(bufnr)
    local backend, name = M.state(bufnr)
    if not backend then
        return
    end
    attached[bufnr] = { backend = backend, name = name }
    blame.clear_cache(bufnr)
    backend.invalidate(bufnr)
    signs.refresh(bufnr, backend)
    if on_attach_callback then
        on_attach_callback(bufnr, name, backend)
    end
end

local function report(err)
    if err then
        vim.notify("vcssigns: " .. err, vim.log.levels.ERROR)
    end
end

local subcommands = { "setup", "refresh", "stage_hunk", "reset_hunk" }

--- @param params table Command parameters from nvim_create_user_command
function M.command(params)
    local args = vim.split(params.args or "", "%s+", { trimempty = true })
    local sub = table.remove(args, 1) or "refresh"

    if sub == "setup" then
        M.setup()
        return
    end

    local bufnr = vim.api.nvim_get_current_buf()
    local backend, name = M.state(bufnr)
    if not backend then
        report "buffer is not in a supported repository"
        return
    end

    if sub == "refresh" then
        attach(bufnr)
        return
    end

    if sub ~= "stage_hunk" and sub ~= "reset_hunk" then
        report("unknown subcommand: " .. sub)
        return
    end

    local top, bot
    if params.range > 0 then
        top, bot = params.line1, params.line2
    else
        top, bot = vim.fn.line ".", vim.fn.line "."
    end

    if sub == "reset_hunk" then
        report(backend.reset_selection(bufnr, top, bot))
        return
    end

    local message = table.concat(args, " ")
    if name ~= "git" and message == "" then
        local answer = vim.ui.input { prompt = "Commit message: " }
        if answer == nil or (name == "hg" and answer == "") then
            return
        end
        message = answer
    end
    report(backend.stage_selection(bufnr, top, bot, message))
end

--- @param arglead string
--- @return string[]
function M.complete(arglead)
    return vim.tbl_filter(function(sub)
        return vim.startswith(sub, arglead)
    end, subcommands)
end

function M.setup(opts)
    opts = opts or {}
    on_attach_callback = opts.on_attach
        or require "default.plugin.vcssigns.on_attach"

    local group = vim.api.nvim_create_augroup("vcssigns", { clear = true })
    for _, event in ipairs { "BufReadPost", "BufNewFile", "BufWritePost" } do
        vim.api.nvim_create_autocmd(event, {
            group = group,
            callback = function(args)
                attach(args.buf)
            end,
        })
    end
    vim.api.nvim_create_autocmd("CursorMoved", {
        group = group,
        callback = function(args)
            local backend, name = M.state(args.buf)
            blame.schedule(args.buf, backend, name)
        end,
    })
    for _, event in ipairs { "TextChanged", "TextChangedI", "TextChangedT" } do
        vim.api.nvim_create_autocmd(event, {
            group = group,
            callback = function(args)
                local backend = M.state(args.buf)
                signs.schedule(args.buf, backend)
                word.schedule(args.buf, backend)
            end,
        })
    end

    vim.api.nvim_create_user_command("VcsSigns", M.command, {
        range = true,
        nargs = "*",
        complete = M.complete,
        force = true,
        desc = "Stage or reset the selected lines in git, hg, and jj",
    })
end

M.setup()

return M
