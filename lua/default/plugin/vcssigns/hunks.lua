-- Hunk engine shared by the git, hg, and jj backends of vcssigns.
--
-- Hunks come from vim.text.diff over line arrays. The range algorithm follows
-- gitsigns and hgsigns: a visual range is merged into one hunk whose added
-- side is the literal selected lines and whose removed side is the base span
-- those lines replaced.

local M = {}

--- @class Vcssigns.Hunk
--- @field removed {start: integer, count: integer, lines: string[]}
--- @field added {start: integer, count: integer, lines: string[]}
--- @field vend integer Last line the hunk covers on the added side.
--- @field type 'add' | 'delete' | 'change'

--- @param old_start integer 1-based, 0 when the hunk starts before line 1
--- @param old_count integer
--- @param new_start integer
--- @param new_count integer
--- @return Vcssigns.Hunk
local function new_hunk(old_start, old_count, new_start, new_count)
    return {
        removed = { start = old_start, count = old_count, lines = {} },
        added = { start = new_start, count = new_count, lines = {} },
        vend = new_start + math.max(new_count - 1, 0),
        type = new_count == 0 and "delete"
            or old_count == 0 and "add"
            or "change",
    }
end

--- Diff two line arrays into hunks. Line arrays carry no trailing newline
--- marker, so a missing final EOL stays invisible here.
--- @param old_lines string[]
--- @param new_lines string[]
--- @return Vcssigns.Hunk[]
function M.diff(old_lines, new_lines)
    local raw = vim.text.diff(
        table.concat(old_lines, "\n"),
        table.concat(new_lines, "\n"),
        { result_type = "indices" }
    )

    local hunks = {}
    for _, r in ipairs(raw) do
        local old_start, old_count, new_start, new_count =
            r[1], r[2], r[3], r[4]
        local h = new_hunk(old_start, old_count, new_start, new_count)
        for i = old_start, old_start + old_count - 1 do
            h.removed.lines[#h.removed.lines + 1] = old_lines[i] or ""
        end
        for i = new_start, new_start + new_count - 1 do
            h.added.lines[#h.added.lines + 1] = new_lines[i] or ""
        end
        table.insert(hunks, h)
    end
    return hunks
end

--- Merge every hunk that intersects [top, bot] into one hunk. The added side
--- becomes the range itself, the removed side is the base span it replaced.
--- Returns nil when the range touches no hunk. Algorithm adopted from
--- gitsigns Hunks.create_partial_hunk.
--- @param hunks Vcssigns.Hunk[]
--- @param top integer
--- @param bot integer
--- @return Vcssigns.Hunk?
function M.partial(hunks, top, bot)
    local pretop, precount = top, bot - top + 1
    local unused = 0

    for _, h in ipairs(hunks) do
        local added_in_hunk = h.added.count - h.removed.count
        local added_in_range = 0

        if h.added.start >= top and h.vend <= bot then
            added_in_range = added_in_hunk
        else
            local added_above_bot =
                math.max(0, bot + 1 - (h.added.start + h.removed.count))
            local added_above_top =
                math.max(0, top - (h.added.start + h.removed.count))

            if h.added.start >= top and h.added.start <= bot then
                added_in_range = added_above_bot
            elseif h.vend >= top and h.vend <= bot then
                added_in_range = added_in_hunk - added_above_top
                pretop = pretop - added_above_top
            elseif h.added.start <= top and h.vend >= bot then
                added_in_range = added_above_bot - added_above_top
                pretop = pretop - added_above_top
            else
                unused = unused + 1
            end

            if top > h.vend then
                pretop = pretop - added_in_hunk
            end
        end

        precount = precount - added_in_range
    end

    if unused == #hunks then
        return nil
    end

    if precount == 0 then
        pretop = pretop - 1
    end

    return new_hunk(pretop, precount, top, bot - top + 1)
end

--- Fill the two sides of a partial hunk from their source arrays.
--- @param h Vcssigns.Hunk Result of [[M.partial]]
--- @param old_lines string[] Base content
--- @param new_lines string[] Buffer content
--- @param top integer
--- @param bot integer
function M.fill(h, old_lines, new_lines, top, bot)
    h.added.lines = vim.list_slice(new_lines, top, bot)
    h.removed.lines = vim.list_slice(
        old_lines,
        h.removed.start,
        h.removed.start + h.removed.count - 1
    )
end

--- Apply a hunk to text, or revert it when reverse is set.
--- @param text string[]
--- @param h Vcssigns.Hunk
--- @param reverse? boolean
--- @return string[]
function M.apply(text, h, reverse)
    local removed = reverse and h.added or h.removed
    local added = reverse and h.removed or h.added

    local start = removed.start
    if removed.count == 0 then
        -- A zero count side points at the line before the insertion point.
        start = start + 1
    end

    local out = {}
    if start > 1 then
        vim.list_extend(out, vim.list_slice(text, 1, start - 1))
    end
    if added.count > 0 then
        vim.list_extend(out, added.lines)
    end
    local tail = start + removed.count
    if tail <= #text then
        vim.list_extend(out, vim.list_slice(text, tail, #text))
    end
    return out
end

--- Build a unified diff that applies hunks to a base file. Both starts come
--- from the hunk as diffed: the old side points at the base line, and the new
--- side points at the line in the patched file. Shifting the new start by an
--- accumulated offset moves insertions to the wrong line under git apply.
--- @param relpath string
--- @param hunks Vcssigns.Hunk[]
--- @param mode_bits? string Default 100644
--- @param invert? boolean Swap the two sides
--- @return string[]
function M.patch(relpath, hunks, mode_bits, invert)
    local lines = {
        ("diff --git a/%s b/%s"):format(relpath, relpath),
        ("index 000000..000000 %s"):format(mode_bits or "100644"),
        ("--- a/%s"):format(relpath),
        ("+++ b/%s"):format(relpath),
    }

    for _, h in ipairs(hunks) do
        local old_start, old_count = h.removed.start, h.removed.count
        local new_start, new_count = h.added.start, h.added.count
        local old_side, new_side = h.removed.lines, h.added.lines

        if invert then
            old_start, old_count = h.added.start, h.added.count
            new_start, new_count = h.removed.start, h.removed.count
            old_side, new_side = h.added.lines, h.removed.lines
        end

        table.insert(
            lines,
            ("@@ -%d,%d +%d,%d @@"):format(
                old_start,
                old_count,
                new_start,
                new_count
            )
        )
        for _, l in ipairs(old_side) do
            lines[#lines + 1] = "-" .. l
        end
        for _, l in ipairs(new_side) do
            lines[#lines + 1] = "+" .. l
        end
    end
    return lines
end

return M
