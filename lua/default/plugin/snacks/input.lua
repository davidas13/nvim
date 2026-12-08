-- Setup ------------------------------------------------------------------- {{{
-- snacks.input module config.
-- Styled to sit on the cmdline row at the bottom of the screen, borderless and
-- full width, so prompts read like the built-in cmdline. Snacks.input always
-- opens a real window, the cmdline itself cannot host one.
return {
    enabled = true,
    icon_pos = false,
    prompt_pos = "left",
    win = {
        style = "input",
        border = "none",
        height = 1,
        col = 0,
        width = function()
            return vim.o.columns
        end,
        row = function()
            return vim.o.lines - math.max(vim.o.cmdheight, 1)
        end,
    },
}
-- }}}
