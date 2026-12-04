-- Wiring spec -----------------------------------------------------------------
-- The plugin wiring drifts in three quiet ways: a filetype chain names a
-- formatter conform does not know, a dap adapter points at a mason binary that
-- mason does not ship, and a spec pin survives that no vim.pack.add call reads.
-- Each case below fails at the exact drifting line instead of at the next startup.
local repo = vim.fn.getcwd()

local function lua_files(dir)
    return vim.fn.globpath(dir, "**/*.lua", false, true) or {}
end

local function file_sources(dir)
    local sources = {}
    for _, path in ipairs(lua_files(dir)) do
        sources[#sources + 1] = table.concat(vim.fn.readfile(path), "\n")
    end
    return sources
end

describe("plugin wiring", function()
    it(
        "should name a formatter conform knows in every filetype chain",
        function()
            local infos = require("conform").list_all_formatters()
            local unknown = {}
            for _, info in ipairs(infos) do
                if
                    info.available_msg
                    and info.available_msg:find("Unknown formatter", 1, true)
                then
                    unknown[#unknown + 1] = info.name
                end
            end
            table.sort(unknown)
            assert.are.same(
                {},
                unknown,
                "every formatter in formatters_by_ft must resolve, unknown: "
                    .. table.concat(unknown, ", ")
            )
        end
    )

    it(
        "should point every mason dap adapter at a binary mason ships",
        function()
            local prefix = vim.fn.stdpath "data" .. "/mason/bin/"
            local missing = {}
            for name, adapter in pairs(require("dap").adapters) do
                local command = adapter.command
                    or (adapter.executable and adapter.executable.command)
                if command and vim.startswith(command, prefix) then
                    if vim.fn.executable(command) ~= 1 then
                        missing[#missing + 1] = name .. " -> " .. command
                    end
                end
            end
            table.sort(missing)
            assert.are.same(
                {},
                missing,
                "every mason adapter command must be executable, missing: "
                    .. table.concat(missing, ", ")
            )
        end
    )

    it(
        "should read every declared spec pin from a vim.pack.add call",
        function()
            local sources = file_sources(repo .. "/lua")
            local unread = {}
            for key in pairs(require "specs") do
                local needle = "specs[\"" .. key .. "\"]"
                local found = false
                for _, text in ipairs(sources) do
                    if text:find(needle, 1, true) then
                        found = true
                        break
                    end
                end
                if not found then
                    unread[#unread + 1] = key
                end
            end
            table.sort(unread)
            assert.are.same(
                {},
                unread,
                "every spec pin must be added by some module, unread: "
                    .. table.concat(unread, ", ")
            )
        end
    )

    it(
        "should load every default profile module from a profile tree",
        function()
            local sources = file_sources(repo .. "/lua")
            local orphans = {}
            for _, path in ipairs(lua_files(repo .. "/lua/default/plugin")) do
                local rel = path:gsub("^" .. repo .. "/lua/", "")
                local module =
                    rel:gsub("%.lua$", ""):gsub("/", "."):gsub("%.init$", "")
                -- Plain find on the quoted name: a pattern find would treat the hyphen in
                -- module names like mini-ai as a lazy quantifier and never match.
                local needle = "\"" .. module .. "\""
                local found = false
                for _, text in ipairs(sources) do
                    if text:find(needle, 1, true) then
                        found = true
                        break
                    end
                end
                if not found then
                    orphans[#orphans + 1] = module
                end
            end
            table.sort(orphans)
            assert.are.same(
                {},
                orphans,
                "every plugin module must be required by a profile tree, orphaned: "
                    .. table.concat(orphans, ", ")
            )
        end
    )

    it(
        "should register the triforce group maps in the default profile",
        function()
            -- No explicit require here: the profile tree must have loaded the
            -- module before the specs run, or the maps stay missing at startup.
            assert.is_true(
                package.loaded["default.plugin.triforce"] ~= nil,
                "the default profile tree must require default.plugin.triforce"
            )
            local map = vim.fn.maparg("<leader>\"p", "n", false, true)
            assert.are.equal(
                "Open Triforce Profile",
                type(map) == "table" and map.desc or nil,
                "the <leader>\"p map must carry the triforce description"
            )
        end
    )
end)
