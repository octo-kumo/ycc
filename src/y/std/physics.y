// Discrete planar queries and kinematic contacts. The caller owns the clock,
// object identity and steering. Positions are copies, never scene handles.
import std.math;
import std.spatial as s;

export { Grid, add, remove, clear, position, nearest, exclude, separate, slide, outside };

type Circle = value { center: s.Vec2, radius: float }
// Reuse one link per slot, keeping the fields tested together on a single
// traversal. Keys let clear and relocate find old bins without re-binning.
type Link = { x: float, y: float, layer: long, mask: long, next: long, key: long }

/** Bounded point index. Slots are zero-based and stable until clear. Treat
storage as private; each slot can belong to several collision layers. */
type Grid = {
    lower: s.Vec2, upper: s.Vec2, scale: float, cols: long, rows: long,
    head: [long], links: [Link], count: long, mask: long, moved: bool,
    blocks: [Circle]
}

def finite(p: s.Vec2) { math.is_finite(p.x) && math.is_finite(p.y) }

def new Grid(lower: s.Vec2, upper: s.Vec2, cell = 1.0) {
    let width = math.ceil((upper.x - lower.x) / cell)
    let height = math.ceil((upper.y - lower.y) / cell)
    assert cell > 0 && math.is_finite(1.0 / cell), "invalid grid cell size"
    assert width > 0 && height > 0 && width * height <= 16777216, "invalid grid dimensions"
    let cols = width as long
    let rows = height as long
    { lower, upper, scale: 1.0 / cell, cols, rows, head: range(cols * rows).fill(-1),
        links: [], count: 0, mask: 0, moved: false, blocks: [] }
}

def (g: Grid) col(x: float) { clamp((x - g.lower.x) * g.scale, 0.0, (g.cols - 1) as float) as long }
def (g: Grid) row(y: float) { clamp((y - g.lower.y) * g.scale, 0.0, (g.rows - 1) as float) as long }
def (g: Grid) bin(p: s.Vec2) { g.row(p.y) * g.cols + g.col(p.x) }

/** Reset the snapshot, including exclusions, without replacing the buffers. */
def (g: Grid) clear() -> void {
    // Clear only previously occupied bins. A removed slot remains linked
    // (with layer zero) until this reset. Slot -1 ends a bin.
    for i in 0..g.count { g.head[g.links[i].key] = -1 }
    while g.blocks.length { g.blocks.pop() }
    g.count = 0
    g.mask = 0
    g.moved = false;
}

// Each link summarizes all layers at or behind it. Unlinking a point
// may leave extra bits but cannot hide a match. Insert only at the head.
def (g: Grid) insert(slot: long, entry: Link, key: long) -> void {
    let next = g.head[key]
    entry.mask = next < 0 ? entry.layer : entry.layer | g.links[next].mask
    entry.next = next
    entry.key = key
    g.head[key] = slot;
}

/** Add a point and return its slot. Outlying points retain their actual
coordinates but share the nearest edge bin. */
def (g: Grid) add(p: s.Vec2, layer = 1) -> long {
    assert finite(p) && layer != 0, "invalid grid point or layer"
    let slot = g.count
    if slot == g.links.length { g.links += { x: 0.0, y: 0.0, layer: 0, mask: 0, next: -1, key: 0 } }
    let entry = g.links[slot]
    entry.x = p.x
    entry.y = p.y
    entry.layer = layer
    g.insert(slot, entry, g.bin(p))
    g.count++
    g.mask |= layer
    slot
}

def (g: Grid) at(slot: long) -> Link {
    assert slot >= 0 && slot < g.count, "invalid slot"
    g.links[slot]
}

/** Immediately exclude a slot from queries and contacts. */
def (g: Grid) remove(slot: long) -> void { g.at(slot).layer = 0; }

def (g: Grid) position(slot: long) -> s.Vec2 {
    let entry = g.at(slot)
    s.vec2(entry.x, entry.y)
}

def square(x: float, y: float) { x * x + y * y }

// Internal callers use -1 for absence, so repeated contact probes need
// neither a callback nor an array of candidates.
def (g: Grid) closest(p: s.Vec2, radius: float, mask: long, skip: long) -> long {
    if !(mask & g.mask) { return -1 }
    let best = radius * radius
    let found = -1
    let px = p.x
    let py = p.y
    let left = g.col(px - radius)
    let right = g.col(px + radius) + 1
    let bottom = g.row(py + radius) + 1
    let head = g.head
    let links = g.links
    for y in g.row(py - radius)..bottom {
        let row = y * g.cols
        for key in row + left..row + right {
            let i = head[key]
            if mask != -1 && i >= 0 && !(mask & links[i].mask) { continue }
            while i >= 0 {
                let q = links[i]
                let d = square(q.x - px, q.y - py)
                if d <= best && i != skip && (q.layer & mask) && (d < best || found < 0 || i < found) {
                    found = i
                    best = d
                }
                i = q.next
            }
        }
    }
    found
}

/** Nearest slot within the inclusive radius. Ties favor the lowest slot,
independent of bin size or the order of in-place moves. */
def (g: Grid) nearest(p: s.Vec2, radius: float, mask = -1, skip = -1) -> long? {
    assert finite(p) && radius >= 0 && math.is_finite(radius), "invalid proximity query"
    let i = g.closest(p, radius, mask, skip)
    i < 0 ? none : some(i)
}

/** Push an interior point to the rim. At the exact center, choose +Y. */
def outside(p: s.Vec2, center: s.Vec2, radius: float) -> s.Vec2 {
    assert finite(p) && finite(center) && math.is_finite(radius) && radius >= 0, "invalid circle"
    let offset = p - center
    // In the ordinary range both length and unit use this same root.
    let n = offset.dot(offset)
    if n >= 1e-300 && n <= 1e300 {
        let d = math.sqrt(n)
        if d >= radius { return p }
        return s.vec2(center.x + offset.x / d * radius, center.y + offset.y / d * radius)
    }
    if offset.length() >= radius { return p }
    if !offset.x && !offset.y { return s.vec2(center.x, center.y + radius) }
    center + offset.unit() * radius
}

/** Add a static circular exclusion for moving centers, not a query target.
Include the mover's own radius when specifying the clearance. */
def (g: Grid) exclude(center: s.Vec2, radius: float) -> void {
    assert finite(center) && radius > 0 && math.is_finite(radius), "invalid exclusion"
    let block: Circle = { center, radius }
    g.blocks += block
}

def (g: Grid) relocate(i: long, p: s.Vec2) -> void {
    let entry = g.links[i]
    let old = entry.key
    let key = g.bin(p)
    if old != key {
        let link = g.head[old]
        if link == i { g.head[old] = entry.next }
        else {
            let before = g.links[link]
            while before.next != i { before = g.links[before.next] }
            before.next = entry.next
        }
        g.insert(i, entry, key)
        g.moved = true
    }
    entry.x = p.x
    entry.y = p.y;
}

/** Share overlap corrections between proposed positions. The grid itself
stays at the beginning of the step until you commit the moves with slide. */
def (g: Grid) separate(targets: [s.Vec2], spacing: float, sidestep = 0.0) -> void {
    assert targets.length == g.count && spacing > 0 && math.is_finite(spacing), "invalid crowd"
    assert abs(sidestep) <= 1.0, "sidestep must be in [-1, 1]"
    let links = g.links
    let reach = spacing
    for i in 0..targets.length {
        let q = links[i]
        if !q.layer { continue }
        let p = targets[i]
        assert finite(p), "invalid target"
        reach = max(reach, spacing + max(abs(p.x - q.x), abs(p.y - q.y)))
    }
    let limit = spacing * spacing
    for i in 0..targets.length {
        if !links[i].layer { continue }
        let p = targets[i]
        let left = g.col(p.x - reach)
        let right = g.col(p.x + reach) + 1
        let bottom = g.row(p.y + reach) + 1
        // Before any moves each chain descends in slot order.
        let stop = g.moved ? -1 : i
        for y in g.row(p.y - reach)..bottom {
            let row = y * g.cols
            for key in row + left..row + right {
                let link = g.head[key]
                while link > stop {
                    let j = link
                    let entry = links[j]
                    link = entry.next
                    if j <= i || !entry.layer { continue }
                    let q = targets[j]
                    let dx = q.x - p.x
                    let dy = q.y - p.y
                    let d = square(dx, dy)
                    if d >= limit { continue }
                    if !d {
                        let angle = ((i + j) as float) * 2.39996
                        dx = math.cos(angle) * spacing * 0.5
                        dy = math.sin(angle) * spacing * 0.5
                    } else {
                        let scale = 0.5 * (spacing / math.sqrt(d) - 1.0)
                        dx *= scale
                        dy *= scale
                    }
                    let correction = s.vec2(dx - sidestep * dy, dy + sidestep * dx)
                    p = p - correction
                    targets[j] = q + correction
                }
            }
        }
        targets[i] = p
    }
}

/** Resolve a proposed endpoint against the bounds, exclusions and nearby
points. Commit immediately on success. If wedged, prefer the original point;
return none without moving if even that position is obstructed. */
def (g: Grid) slide(slot: long, target: s.Vec2, spacing: float, mask = -1) -> s.Vec2? {
    let entry = g.at(slot)
    assert entry.layer != 0 && finite(target) && spacing >= 0 && math.is_finite(spacing), "invalid move"
    let start = s.vec2(entry.x, entry.y)
    let p = target
    // Re-query after each projection: even a small correction can cross a
    // bin boundary or put us back inside a previously tested obstacle.
    for attempt in 0..6 {
        if attempt == 5 { p = start }
        p.x = clamp(p.x, g.lower.x, g.upper.x)
        p.y = clamp(p.y, g.lower.y, g.upper.y)
        let blocked = false
        for b in g.blocks {
            if square(p.x - b.center.x, p.y - b.center.y) < b.radius * b.radius {
                p = outside(p, b.center, b.radius * 1.000000001)
                blocked = true
            }
        }
        if blocked { continue }
        if spacing > 0 {
            let i = g.closest(p, spacing, mask, slot)
            if i >= 0 {
                let hit = g.links[i]
                let q = s.vec2(hit.x, hit.y)
                if square(p.x - q.x, p.y - q.y) < spacing * spacing {
                    p = outside(p, q, spacing * 1.000000001)
                    continue
                }
            }
        }
        if p != start { g.relocate(slot, p) }
        return some(p)
    }
    none
}
