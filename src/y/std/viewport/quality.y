// Wall-time feedback, independent of the window clock and GPU backend.
export { Controller, controller, reset, settle, sample };

type Controller = {
    adaptive: bool, ceiling: float, minimum: float, scale: float, render_us: long,
    warmup: long, count: long, total: long, fastest: long, slowest: long, recovery: long,
    probe_us: long, prior_scale: float, blocked_us: long
}

def controller(adaptive: bool, scale = 1.0, minimum = 0.60) -> Controller {
    assert scale > 0 && scale <= 1 && minimum > 0 && minimum <= 1, "expected scene resolution fractions in (0, 1]"
    { adaptive, ceiling: scale, minimum: min(scale, minimum), scale, render_us: 0,
        warmup: 3, count: 0, total: 0, fastest: 0, slowest: 0, recovery: 0,
        probe_us: 0, prior_scale: scale, blocked_us: 0 }
}

// Skip allocation, pipeline warmup and delayed queue stalls after a resize.
def (c: Controller) settle() -> void {
    c.warmup = 3
    c.count = 0
    c.recovery = 0
}

def (c: Controller) reset() -> void {
    c.settle()
    c.probe_us = 0
    c.blocked_us = 0
}

def (c: Controller) sample(work: long, period: long, rendered: bool) -> void {
    c.render_us = rendered ? work : 0
    if !rendered || !period || !c.adaptive || c.minimum == c.ceiling { return }
    if c.warmup { c.warmup--; return }
    // Drop both extremes. Average the rest, since an asynchronous renderer
    // can spend much of several frames' work in just one queue wait.
    if !c.count { c.fastest = work; c.slowest = work; c.total = 0 }
    c.fastest = min(c.fastest, work)
    c.slowest = max(c.slowest, work)
    c.total += work
    c.count++
    if c.count < 12 { return }
    let cost = (c.total - c.fastest - c.slowest) / (c.count - 2)
    c.count = 0
    let slow = cost * 10 > period * 11
    // One trial step must actually help. Undo a fruitless cut and don't
    // probe the same load again (CPU work, fixed-cost shadows, feeds, ...).
    if slow && c.probe_us && cost * 100 >= c.probe_us * 95 {
        c.scale = c.prior_scale
        c.blocked_us = c.probe_us
        c.probe_us = 0
        c.settle()
        return
    }
    c.probe_us = 0
    if !slow || abs(cost - c.blocked_us) * 4 > c.blocked_us { c.blocked_us = 0 }
    if slow && !c.blocked_us && c.scale > c.minimum {
        c.probe_us = cost
        c.prior_scale = c.scale
        // Snap at the bound: decimal step rounding must not trigger one
        // more probe with an identically sized target.
        c.scale = c.scale - c.minimum <= 0.100001 ? c.minimum : c.scale - 0.10
        c.settle()
        return
    }
    // Five comfortable windows before each half-step up; hold near budget.
    if cost * 4 >= period * 3 || c.scale >= c.ceiling { c.recovery = 0; return }
    c.recovery++
    if c.recovery == 5 {
        c.scale = c.ceiling - c.scale <= 0.050001 ? c.ceiling : c.scale + 0.05
        c.settle()
    }
}
