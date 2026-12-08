local specs = require "specs"

vim.pack.add { specs["plenary.nvim"], specs["snacks.nvim"] }
require("snacks").setup { input = require "default.plugin.snacks.input" }

describe("snacks input", function()
    it("opens on the cmdline row, borderless and full width", function()
        local snacks = require "snacks"
        local win = snacks.input(
            { prompt = "Commit message: " },
            function() end
        )
        assert.is_true(win:valid(), "input window should be open")
        local config = vim.api.nvim_win_get_config(win.win)
        assert.are.equal(
            "editor",
            config.relative,
            "input should anchor to the editor"
        )
        assert.are.equal(1, config.height, "input should be one row tall")
        assert.are.equal(0, config.col, "input should start at the left edge")
        assert.are.equal(
            vim.o.lines - math.max(vim.o.cmdheight, 1),
            config.row,
            "input should sit on the first cmdline row"
        )
        assert.are.equal("none", config.border, "input should be borderless")
        win:close()
    end)
end)
