// Unpinned runs exercise both real backends. Pinned runs must never probe.
import std.env;
import std.gfx;

let seen: [gfx.Device] = []
let reject = ""

def workload(probe: gfx.Probe) -> Result<void, gfx.Error> {
    let d = probe.device
    assert !d.closed && d.vendor.length && d.driver.length && d.version.length && d.driver_version.length
    assert !seen.some(old => !old.closed)
    seen += d
    let a = try d.render_target(64, 48, sample_depth: true)
    defer a.close()
    let b = try d.render_target(64, 48)
    defer b.close()
    let frames = 0
    def frame(i: long) -> Result<void, gfx.Error> {
        assert frames++ == i
        try a.clear(0xff000000 + i)
        try b.copy_from(a)
        if reject == "closed" { d.close() }
        if i == 2 && (reject == d.backend || reject == "all") {
            fail { code: "test", message: "workload rejected " + d.backend }
        }
    }
    try probe.measure(frame)
    assert frames == 4 && d.copies == 4 && !d.readbacks && probe.us > 0
    assert probe.measure(frame) is Err<gfx.Error>
}

def check() -> Result<void, gfx.Error> {
    let p = new gfx.Profile("copies\tv1\n64x48", "renderer-1", workload, cache: "truncated")
    let pin = env.get("GFX_BACKEND") ?? "auto"
    if pin != "auto" {
        let d = try gfx.open(profile: p)
        defer d.close()
        assert d.backend == pin && !seen.length && p.cache == "truncated"
        println(p.report)
        return
    }
    for backend in ["gles", "vulkan"] {
        let d = try gfx.open(backend: backend, profile: p)
        assert d.backend == backend
        let target = try d.render_target(7, 5)
        try target.clear(0xff88ddaa)
        try d.finish()
        try d.finish()
        assert !d.readbacks && !d.copies && d.allocations == 1
        target.close()
        d.close()
        assert d.finish() is Err<gfx.Error>
    }
    let pinned = try gfx.open(adapter: 0, profile: p)
    assert pinned.backend == "vulkan" && pinned.adapter == 0
    pinned.close()
    assert gfx.open(adapter: 64, profile: p) is Err<gfx.Error>
    let invalid = new gfx.Profile("", "renderer-1", workload)
    if let { error: e } = gfx.open(profile: invalid) { assert e.code == "profile" }
    else { assert false }
    assert !seen.length && p.cache == "truncated"

    let first = try gfx.open(require: "sample_depth", profile: p)
    println(p.report)
    assert seen.some(d => d.backend == "gles") && seen.some(d => d.backend == "vulkan")
    assert !seen.some(d => !d.closed || d.live_targets != 0)
    assert !first.closed && !first.copies && !first.allocations
    let original = p.cache
    let rows = original.lines()
    assert rows.length == seen.length && rows[0].contains("\t" + first.backend + "\t")
    first.close()
    let revised = new gfx.Profile(p.workload, "renderer-2", workload, cache: original)
    let update = try gfx.open(profile: revised)
    update.close()
    assert seen.length == 2 * rows.length
    let before = seen.length
    // Force either backend to win using its real key, independent of timing noise.
    for preferred in ["vulkan", "gles"] {
        let scores: [str] = []
        for row in rows {
            let us = row.contains("\t" + preferred + "\t") ? "2" : "40"
            scores += row[:row.last_index_of("\t") + 1] + us
        }
        p.cache = join(scores, "\n")
        let hit = try gfx.open(profile: p)
        assert hit.backend == preferred && seen.length == before && p.report.contains("cached")
        hit.close()
    }
    // Poison a single row at a time: schema, workload, renderer, surface,
    // backend, index, vendor, model id/name, driver/API version, then timing.
    let original_fields = rows[0].split("\t")
    assert original_fields.length == 12
    for field in 0..original_fields.length {
        let fields = original_fields[:]
        fields[field] = "stale"
        let stale = rows[:]
        stale[0] = join(fields, "\t")
        p.cache = join(stale, "\n")
        let current = try gfx.open(profile: p)
        current.close()
        assert seen.length == before + field + 1 && p.report.contains("measured")
    }
    p.cache = ""
    reject = "gles"
    let fallback = try gfx.open(profile: p)
    assert fallback.backend == "vulkan" && p.report.contains("workload rejected gles")
    assert !p.cache.contains("\tgles\t")
    fallback.close()
    reject = "all"
    p.cache = ""
    if let { error: e } = gfx.open(profile: p) {
        assert e.code == "profile" && e.message.contains("rejected gles") && e.message.contains("rejected vulkan")
    } else { assert false }
    reject = "closed"
    if let { error: e } = gfx.open(profile: p) {
        assert e.code == "profile" && e.message.contains("device closed")
    } else { assert false }
    assert !p.cache && !seen.some(d => !d.closed)
    reject = ""
    let n = seen.length
    match gfx.open(require: "hardware", profile: p) {
        { value: d } => { assert !d.software; d.close() },
        { error: e } => { assert e.code == "unsupported" && e.message.contains("hardware") }
    }
    assert !seen[n:].some(d => d.software || !d.closed)
}
if let { error: e } = check() { eprintln(e.code, ": ", e.message); exit(1) }
