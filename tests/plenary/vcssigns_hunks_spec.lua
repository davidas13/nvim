local hunks = require "default.plugin.vcssigns.hunks"

local function changed_lines()
    local old = { "keep", "a", "b", "keep2", "c", "keep3" }
    local new = { "keep", "A", "B", "keep2", "C", "keep3" }
    return old, new, hunks.diff(old, new)
end

local function patch_lines(relpath, hunk)
    return table.concat(hunks.patch(relpath, { hunk }), "\n")
end

describe("vcssigns hunk engine", function()
    it("should report both sides when lines change", function()
        local _, _, found = changed_lines()

        assert.are.same({
            removed = { start = 2, count = 2, lines = { "a", "b" } },
            added = { start = 2, count = 2, lines = { "A", "B" } },
            vend = 3,
            type = "change",
        }, found[1], "the first hunk reports both sides")
        assert.are.same({
            removed = { start = 5, count = 1, lines = { "c" } },
            added = { start = 5, count = 1, lines = { "C" } },
            vend = 5,
            type = "change",
        }, found[2], "the second hunk reports both sides")
    end)

    it("should report no hunk when the line arrays match", function()
        local lines = { "a", "b", "c" }

        assert.are.same(
            {},
            hunks.diff(lines, lines),
            "matching arrays produce no hunk"
        )
    end)

    it("should report an empty old side when lines are inserted", function()
        local found = hunks.diff({ "one", "two" }, { "one", "mid", "two" })

        assert.are.same({
            removed = { start = 1, count = 0, lines = {} },
            added = { start = 2, count = 1, lines = { "mid" } },
            vend = 2,
            type = "add",
        }, found[1], "an insert has an empty old side")
    end)

    it("should report an empty new side when lines are deleted", function()
        local found = hunks.diff({ "a", "b", "c" }, { "a", "c" })

        assert.are.same({
            removed = { start = 2, count = 1, lines = { "b" } },
            added = { start = 1, count = 0, lines = {} },
            vend = 1,
            type = "delete",
        }, found[1], "a delete has an empty new side")
    end)

    describe("visual range", function()
        it("should keep the whole hunk when the range covers it", function()
            local old, new, found = changed_lines()
            local h = hunks.partial(found, 2, 3)
            hunks.fill(h, old, new, 2, 3)

            assert.are.same(
                { "a", "b" },
                h.removed.lines,
                "removed side covers the range"
            )
            assert.are.same(
                { "A", "B" },
                h.added.lines,
                "added side is the range"
            )
            assert.are.equal(
                2,
                h.removed.start,
                "removed start is the base line"
            )
            assert.are.equal(3, h.vend, "vend is the last range line")
        end)

        it("should clip the hunk when the range starts inside it", function()
            local old, new, found = changed_lines()
            local h = hunks.partial(found, 2, 2)
            hunks.fill(h, old, new, 2, 2)

            assert.are.same(
                { "a" },
                h.removed.lines,
                "removed side clips to the range start"
            )
            assert.are.same(
                { "A" },
                h.added.lines,
                "added side clips to the range start"
            )
            assert.are.equal(
                2,
                h.removed.start,
                "removed start stays at the base line"
            )
        end)

        it("should clip the hunk when the range ends inside it", function()
            local old, new, found = changed_lines()
            local h = hunks.partial(found, 3, 3)
            hunks.fill(h, old, new, 3, 3)

            assert.are.same(
                { "b" },
                h.removed.lines,
                "removed side clips to the range end"
            )
            assert.are.same(
                { "B" },
                h.added.lines,
                "added side clips to the range end"
            )
            assert.are.equal(
                3,
                h.removed.start,
                "removed start follows the clip"
            )
        end)

        it("should merge both hunks when the range spans them", function()
            local old, new, found = changed_lines()
            local h = hunks.partial(found, 2, 5)
            hunks.fill(h, old, new, 2, 5)

            assert.are.same(
                { "a", "b", "keep2", "c" },
                h.removed.lines,
                "removed side spans the merged range"
            )
            assert.are.same(
                { "A", "B", "keep2", "C" },
                h.added.lines,
                "added side spans the merged range"
            )
        end)

        it("should return no hunk when the range touches no change", function()
            local _, _, found = changed_lines()

            assert.is_nil(
                hunks.partial(found, 1, 1),
                "a range away from changes has no hunk"
            )
        end)
    end)

    describe("applying hunks", function()
        it("should produce the changed text when applying all hunks", function()
            local old, new, found = changed_lines()
            local result = old
            for _, h in ipairs(found) do
                result = hunks.apply(result, h)
            end

            assert.are.same(
                new,
                result,
                "applying every hunk produces the changed text"
            )
        end)

        it("should restore the base text when reverting all hunks", function()
            local old, new, found = changed_lines()
            local result = new
            for i = #found, 1, -1 do
                result = hunks.apply(result, found[i], true)
            end

            assert.are.same(
                old,
                result,
                "reverting every hunk produces the base text"
            )
        end)

        it(
            "should change only selected lines when applying a clipped hunk",
            function()
                local old, new, found = changed_lines()
                local h = hunks.partial(found, 3, 3)
                hunks.fill(h, old, new, 3, 3)

                assert.are.same(
                    { "keep", "a", "B", "keep2", "c", "keep3" },
                    hunks.apply(old, h),
                    "a clipped hunk changes only the selected lines"
                )
            end
        )

        it(
            "should insert after the anchor line when applying an addition",
            function()
                local found = hunks.diff(
                    { "one", "two" },
                    { "one", "mid", "two" }
                )

                assert.are.same(
                    { "one", "mid", "two" },
                    hunks.apply({ "one", "two" }, found[1]),
                    "an addition lands after its anchor"
                )
            end
        )

        it("should restore deleted lines when reverting a deletion", function()
            local found = hunks.diff({ "a", "b", "c" }, { "a", "c" })

            assert.are.same(
                { "a", "b", "c" },
                hunks.apply({ "a", "c" }, found[1], true),
                "reverting a deletion restores its lines"
            )
        end)
    end)

    describe("patch text", function()
        it(
            "should point a zero count hunk at the line before the insert when diffed against the base",
            function()
                local found = hunks.diff(
                    { "one", "two" },
                    { "one", "mid", "two" }
                )

                assert.are.equal(
                    "diff --git a/f.txt b/f.txt\n"
                        .. "index 000000..000000 100644\n"
                        .. "--- a/f.txt\n"
                        .. "+++ b/f.txt\n"
                        .. "@@ -1,0 +2,1 @@\n"
                        .. "+mid",
                    patch_lines("f.txt", found[1]),
                    "a zero count hunk points before the insert"
                )
            end
        )

        it(
            "should point an insert at the start at line zero when diffed against the base",
            function()
                local found = hunks.diff({ "a", "b" }, { "N", "a", "b" })
                local h = hunks.partial(found, 1, 1)
                hunks.fill(h, { "a", "b" }, { "N", "a", "b" }, 1, 1)

                assert.are.equal(
                    0,
                    h.removed.start,
                    "the old side starts before line one"
                )
                assert.are.same(
                    {},
                    h.removed.lines,
                    "the old side of a leading insert is empty"
                )
                assert.is_true(
                    patch_lines("f.txt", h):find("@@ -0,0 +1,1 @@", 1, true)
                        ~= nil,
                    "patch header for a leading insert uses zero zero"
                )
            end
        )

        it(
            "should keep later hunk positions when an earlier hunk inserts",
            function()
                local found = hunks.diff(
                    { "1", "2", "3", "4", "5" },
                    { "1", "ins1", "2", "3", "4", "X" }
                )
                local text = table.concat(hunks.patch("f.txt", found), "\n")

                assert.is_true(
                    text:find("@@ -1,0 +2,1 @@", 1, true) ~= nil,
                    "the first insert keeps its position"
                )
                assert.is_true(
                    text:find("@@ -5,1 +6,1 @@", 1, true) ~= nil,
                    "the later change keeps its position"
                )
            end
        )

        it("should swap the two sides when inverted", function()
            local found = hunks.diff({ "one", "two" }, { "one", "mid", "two" })

            assert.are.equal(
                "diff --git a/f.txt b/f.txt\n"
                    .. "index 000000..000000 100644\n"
                    .. "--- a/f.txt\n"
                    .. "+++ b/f.txt\n"
                    .. "@@ -2,1 +1,0 @@\n"
                    .. "-mid",
                table.concat(hunks.patch("f.txt", { found[1] }, true), "\n"),
                "an inverted patch swaps the sides"
            )
        end)
    end)
end)
