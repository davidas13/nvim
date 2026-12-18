# Personal Neovim Configuration

A Neovim config with two profiles, `default` and `minimal`, and plugins managed by `vim.pack`.

## Setup

```
mise install
```

The first launch installs the plugins listed in `lua/specs.lua`. Pinned revisions are recorded in `nvim-pack-lock.json`.

## Choosing a profile

`init.lua` reads the profile name from `stdpath("data") .. "/chosen_config"`, which holds `default` or `minimal`. A missing or invalid value falls back to `default`. Use `:ProfileSwitch` to change profile. Without an argument it opens a floating picker. With one, it takes the name directly, as in `:ProfileSwitch minimal`. Either way it writes the file and restarts. `:ProfileInfo` shows the active profile, its plugins, and its keymaps.

## Layout

| Path | Holds |
|---|---|
| `init.lua` | profile selection and `GIT_EDITOR` setup |
| `lua/default/` | full profile: `colorscheme`, `config`, `plugin` |
| `lua/minimal/` | minimal profile |
| `lua/specs.lua` | plugin specs for `vim.pack` |
| `nvim-pack-lock.json` | locked plugin revisions |
| `scripts/` | headless harnesses: `smoke.lua`, `tabline-test.lua`, `diff-test.lua` |
| `tests/plenary/` | plenary specs |
| `doc/` | help files and guides |

## Commands

| Command | Checks |
|---|---|
| `mise run verify` | Lua formatting with stylua |
| `mise run smoke` | every config module loads |
| `mise run test-plenary` | the plenary specs |
| `mise run test` | tabline labels |
| `mise run test-diff` | diff resolvers and commands |

To run one spec:

```bash
nvim --headless -c 'PlenaryBustedFile tests/plenary/vcssigns_hunks_spec.lua' -c 'qa!'
```

## Docs

- `doc/debugging.txt` (`:h debugging`): how to find and prove a problem.
- `doc/architecture.txt` (`:h architecture`): load order and what each plugin module does.
- `doc/keymaps.txt` (`:h keymaps`): the global keymaps.
- `THIRD_PARTY_NOTICES.md`: credits for third-party code.

## Limitations

The test harnesses run headless. UI behavior, such as window layout or the command-line window, needs a real terminal.
