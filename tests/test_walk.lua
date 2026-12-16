local H = dofile("/h/harness.lua")
require "Computa/Walk"
local W = Computa.Walk

local function mv(i, w, src, sq, dst, dsq)
    return { i = i, id = i, type = "Base.Nails", name = "Nails", w = w, src = src, sq = sq, dst = dst, dsq = dsq }
end
local A, B = "1000,2000,0,1", "1010,2000,0,1"
local sqA, sqB = { x = 1000, y = 2000, z = 0 }, { x = 1010, y = 2000, z = 0 }
local D1, D2 = "1001,2001,0,1", "1030,2000,0,1"
local dsq1, dsq2 = { x = 1001, y = 2001, z = 0 }, { x = 1030, y = 2000, z = 0 }

-- carry limit splits into trips
local trips = W.trips({ mv(1, 4, A, sqA, D1, dsq1), mv(2, 4, A, sqA, D1, dsq1), mv(3, 4, A, sqA, D1, dsq1) }, 10)
H.check("three 4s at carry 10 -> 2 trips", #trips == 2)
H.check("first trip picks 2", #trips[1].pick == 2 and #trips[2].pick == 1)
H.check("order kept", trips[1].pick[1].i == 1 and trips[1].pick[2].i == 2 and trips[2].pick[1].i == 3)

-- heavier than carry still gets its own trip
trips = W.trips({ mv(1, 50, A, sqA, D1, dsq1), mv(2, 1, A, sqA, D1, dsq1) }, 10)
H.check("heavy item alone", #trips == 2 and #trips[1].pick == 1 and trips[1].pick[1].i == 1)
H.check("small follows in next trip", trips[2].pick[1].i == 2)

-- grouped by source (stable), regardless of input interleaving
trips = W.trips({ mv(1, 1, A, sqA, D1, dsq1), mv(2, 1, B, sqB, D1, dsq1), mv(3, 1, A, sqA, D1, dsq1) }, 100)
H.check("one trip", #trips == 1)
H.check("source A first, then B", trips[1].pick[1].i == 1 and trips[1].pick[2].i == 3 and trips[1].pick[3].i == 2)

-- drops grouped per target, nearest first from the last pick square, ties by key
trips = W.trips({ mv(1, 1, A, sqA, D2, dsq2), mv(2, 1, A, sqA, D1, dsq1), mv(3, 1, A, sqA, D2, dsq2) }, 100)
local d = trips[1].drop
H.check("drops grouped", #d == 3 and d[1].dst == D1 and d[2].dst == D2 and d[3].dst == D2)
H.check("drop order within target stable", d[2].i == 1 and d[3].i == 3)
local E1, E2 = "1001,2001,0,2", "1001,2001,0,1"
trips = W.trips({ mv(1, 1, A, sqA, E1, dsq1), mv(2, 1, A, sqA, E2, dsq1) }, 100)
H.check("ties by key", trips[1].drop[1].dst == E2 and trips[1].drop[2].dst == E1)

-- floor items: no src, grouped by square
trips = W.trips({ mv(1, 1, nil, sqA, D1, dsq1), mv(2, 1, nil, sqB, D1, dsq1), mv(3, 1, nil, sqA, D1, dsq1) }, 100)
H.check("floor grouped by square", trips[1].pick[1].i == 1 and trips[1].pick[2].i == 3 and trips[1].pick[3].i == 2)

H.check("empty", #W.trips({}, 10) == 0)
H.check("input not mutated", (function()
    local m = { mv(1, 1, B, sqB, D1, dsq1), mv(2, 1, A, sqA, D1, dsq1) }
    W.trips(m, 10)
    return m[1].i == 1 and m[2].i == 2
end)())

-- reasons
H.check("reasons", H.same(W.REASONS, { path_blocked = "path blocked", container_gone = "container gone",
    no_room = "no room", interrupted = "interrupted", not_found = "not found" }))

-- summary text
H.check("not ok", W.summaryText({ ok = false, error = "Busy" }) == "Busy")
H.check("all in place", W.summaryText({ ok = true, moved = 0, stayed = 0, total = 0 }) == "Everything is already in its place.")
H.check("sorted", W.summaryText({ ok = true, moved = 3, stayed = 0, total = 3 }) == "Sorted 3 items.")
H.check("sorted one", W.summaryText({ ok = true, moved = 1, stayed = 0, total = 1 }) == "Sorted 1 item.")
H.check("cancelled", W.summaryText({ ok = true, cancelled = true, moved = 2, stayed = 0, total = 6 }) == "Sorting stopped: 2 of 6 items moved.")
H.check("stayed", W.summaryText({ ok = true, moved = 2, stayed = 1, total = 3, top = { reason = "no_room", zone = "Tools" } })
    == "Sorted 2 items. 1 stayed: no room in Tools.")
H.check("failed", W.summaryText({ ok = true, moved = 2, stayed = 1, total = 3, top = { reason = "failed" } })
    == "Sorted 2 items. 1 stayed: could not be moved.")
H.check("carried", W.summaryText({ ok = true, moved = 2, stayed = 0, total = 4, carried = 2 })
    == "Sorted 2 items. 2 items are in your inventory: their container is gone.")
H.check("carried list one", W.summaryText({ ok = true, moved = 0, stayed = 0, total = 1, carried = { "Base.Nails" } })
    == "1 item is in your inventory: their container is gone.")
H.done("test_walk")
