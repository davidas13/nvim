local diff = require "default.plugin.diff"
local sources = require "default.plugin.diff.sources"

describe("diff log order", function()
    local repo
    local original_cwd

    local function write(path, text)
        local handle = assert(io.open(path, "w"))
        handle:write(text)
        handle:close()
    end

    local function run(args)
        local result = vim.system(args, { cwd = repo, text = true }):wait()
        assert.are.equal(0, result.code, vim.inspect(result.stderr))
    end

    local function git_at(date, ...)
        local prefix = "GIT_AUTHOR_DATE="
            .. date
            .. " GIT_COMMITTER_DATE="
            .. date
            .. " git -C "
            .. vim.fn.shellescape(repo)
        local words = {}
        for _, word in ipairs { ... } do
            words[#words + 1] = vim.fn.shellescape(word)
        end
        run { "bash", "-c", prefix .. " " .. table.concat(words, " ") }
    end

    local function git_messages(order)
        local flag = order == "topo" and "--topo-order" or "--date-order"
        local result = vim.system(
            { "git", "log", "--format=%s", flag },
            { cwd = repo, text = true }
        ):wait()
        assert.are.equal(0, result.code, vim.inspect(result.stderr))
        local messages = {}
        for line in vim.gsplit(result.stdout, "\n", { plain = true }) do
            if line ~= "" then
                messages[#messages + 1] = line
            end
        end
        return messages
    end

    local function rendered(order)
        pcall(diff.close)
        diff.setup {
            listing_style = "list",
            log_paging = "page",
            log_order = order,
        }
        local panels = diff.repo_log()
        assert.is_true(panels ~= nil, "expected DiffLog panels")
        local messages = {}
        for _, entry in ipairs(panels[1].entries) do
            if entry.row_role == "metadata" then
                messages[#messages + 1] = entry.desc
            end
        end
        return messages
    end

    before_each(function()
        original_cwd = vim.fn.getcwd()
        repo = vim.fn.tempname()
        vim.fn.mkdir(repo, "p")
        run { "git", "init", "-q", "-b", "main" }
        run { "git", "config", "user.email", "test@example.com" }
        run { "git", "config", "user.name", "Test" }
        write(repo .. "/f0", "root\n")
        git_at("2024-01-01T00:00:00Z", "add", ".")
        git_at("2024-01-01T00:00:00Z", "commit", "-qm", "root")
        run { "git", "checkout", "-qb", "side" }
        write(repo .. "/f1", "side one\n")
        git_at("2024-01-02T00:00:00Z", "add", ".")
        git_at("2024-01-02T00:00:00Z", "commit", "-qm", "side-one")
        run { "git", "checkout", "-q", "main" }
        write(repo .. "/f2", "main one\n")
        git_at("2024-01-05T00:00:00Z", "add", ".")
        git_at("2024-01-05T00:00:00Z", "commit", "-qm", "main-one")
        run { "git", "checkout", "-q", "side" }
        write(repo .. "/f3", "side two\n")
        git_at("2024-01-03T00:00:00Z", "add", ".")
        git_at("2024-01-03T00:00:00Z", "commit", "-qm", "side-two")
        run { "git", "checkout", "-q", "main" }
        write(repo .. "/f4", "main two\n")
        git_at("2024-01-06T00:00:00Z", "add", ".")
        git_at("2024-01-06T00:00:00Z", "commit", "-qm", "main-two")
        git_at(
            "2024-01-07T00:00:00Z",
            "merge",
            "--no-ff",
            "-qm",
            "merge side",
            "side"
        )
        vim.cmd.cd(repo)
    end)

    after_each(function()
        pcall(diff.close)
        sources.set_log_order "date"
        diff.setup { log_order = "date", log_paging = "page" }
        vim.cmd.cd(original_cwd)
        vim.wait(200)
        vim.fn.delete(repo, "rf")
    end)

    it("should follow the configured git log order", function()
        local date_expected = git_messages "date"
        local topo_expected = git_messages "topo"
        assert.is_false(
            vim.deep_equal(date_expected, topo_expected),
            "expected the fixture to separate date and topo order"
        )
        assert.are.same(date_expected, rendered "date")
        assert.are.same(topo_expected, rendered "topo")
    end)

    it(
        "should keep its order after another view changes global order",
        function()
            local topo_expected = git_messages "topo"
            pcall(diff.close)
            diff.setup {
                listing_style = "list",
                log_paging = "page",
                log_order = "topo",
            }
            local first = diff.repo_log()
            assert.is_true(first ~= nil, "expected the first DiffLog panels")
            diff.setup {
                listing_style = "list",
                log_paging = "page",
                log_order = "date",
            }
            local second = diff.repo_log()
            assert.is_true(second ~= nil, "expected the second DiffLog panels")
            vim.api.nvim_set_current_win(first[1].win)
            diff.refresh()
            local messages = {}
            for _, entry in ipairs(first[1].entries) do
                if entry.row_role == "metadata" then
                    messages[#messages + 1] = entry.desc
                end
            end
            assert.are.same(topo_expected, messages)
        end
    )
end)
