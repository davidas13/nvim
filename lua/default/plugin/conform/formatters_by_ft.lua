-- Setup ------------------------------------------------------------------- {{{
-- Formatters per filetype.
return {
    lua = { "stylua" },
    python = {
        -- To fix auto-fixable lint errors.
        "ruff_fix",
        -- To run the Ruff formatter.
        "ruff_format",
        -- To organize the imports.
        "ruff_organize_imports",
    },
    c = { "clang_format" },
    h = { "clang_format" },
    cpp = { "clang_format" },
    hpp = { "clang_format" },
    cmake = { "cmake_format" },
    toml = { "taplo" },
    json = { "prettier" },
    svelte = { "prettier" },
    javascript = { "prettier" },
    typescript = { "prettier" },
    javascriptreact = { "prettier" },
    typescriptreact = { "prettier" },
}
-- }}}
