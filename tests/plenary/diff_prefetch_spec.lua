local sources = require "default.plugin.diff.sources"

describe("diff log prefetch", function()
    local repo
    local original_cwd

    local function run(args)
        local result = vim.system(args, { cwd = repo, text = true }):wait()
        assert.are.equal(0, result.code, vim.inspect(result.stderr))
    end

    local function write(path, text)
        local handle = assert(io.open(path, "w"))
        handle:write(text)
        handle:close()
    end

    before_each(function()
        original_cwd = vim.fn.getcwd()
        repo = vim.fn.tempname()
        vim.fn.mkdir(repo, "p")
        write(repo .. "/file.txt", "one\n")
        run { "git", "-C", repo, "init", "-q", "-b", "main" }
        run { "git", "-C", repo, "config", "user.email", "t@example.com" }
        run { "git", "-C", repo, "config", "user.name", "Test" }
        for index = 1, 20 do
            write(repo .. "/file.txt", "revision " .. index .. "\n")
            run { "git", "-C", repo, "add", "." }
            run {
                "git",
                "-C",
                repo,
                "commit",
                "-qm",
                "commit " .. index,
            }
        end
        vim.cmd.cd(repo)
    end)

    after_each(function()
        vim.cmd.cd(original_cwd)
        vim.fn.delete(repo, "rf")
    end)

    local function prefetch_sync(first_row, count)
        local children = sources.repo_log_child_index "git"
        local expected = sources.repo_log_rows(
            "git",
            "unicode",
            nil,
            first_row,
            count,
            children
        )
        local received
        local err
        sources.prefetch_repo_log_rows(
            "git",
            "unicode",
            nil,
            first_row,
            count,
            children,
            function(entries, failure)
                received = entries
                err = failure
            end
        )
        vim.wait(3000, function()
            return received ~= nil or err ~= nil
        end)
        assert.is_nil(err, "expected no prefetch error")
        assert.are.equal(
            #expected,
            #received,
            "expected the same number of rows from " .. first_row
        )
        for index, entry in ipairs(expected) do
            assert.are.equal(
                entry.label,
                received[index].label,
                "expected row " .. index .. " to match the sync path"
            )
        end
    end

    it("should match sync rows from the first row", function()
        prefetch_sync(1, 10)
    end)

    it("should match sync rows from an even row", function()
        prefetch_sync(2, 10)
    end)

    it("should match sync rows from a deeper row", function()
        prefetch_sync(15, 10)
    end)
end)
