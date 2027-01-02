// Simulation time has no dependency on windows, scene views or rendering.
export { Clock, advance, step, speed, alpha, discard_backlog };

const TICK = 1000000000

/** Fixed updates driven by elapsed microseconds. `ticks` counts completed
steps, `pending` is whole steps still due after a bounded catch-up. Change
`speed` and `paused` freely; treat remaining fields as read-only. */
type Clock = {
    hz: long, max_steps: long, ticks: long, pending: long, paused: bool,
    rate: long, phase: long, busy: bool
}
def new Clock(hz = 60, max_steps = 8) {
    assert hz >= 1 && hz <= 4096 && max_steps >= 1, "invalid fixed step settings"
    { hz, max_steps, ticks: 0, pending: 0, paused: false, rate: 1000, phase: 0, busy: false }
}

/** Speed multiplier, rounded to thousandths in [0.001, 128]. Use paused
for a complete stop that also freezes any backlog. */
def (c: Clock) get speed() -> float { c.rate as float / 1000.0 }
def (c: Clock) set speed(multiplier: float) -> void {
    assert multiplier >= 0.001 && multiplier <= 128, "invalid simulation speed"
    c.rate = (multiplier * 1000 + 0.5) as long;
}
/** Interpolate from the previous to the current state. Hold the latest
completed state while running behind. */
def (c: Clock) get alpha() -> float {
    c.pending > 0 ? 1.0 : (c.phase as float) / (TICK as float)
}

/** Explicitly abandon overdue whole ticks, keeping the fractional phase.
Returns the number discarded. Never called automatically. */
def (c: Clock) discard_backlog() -> long {
    let count = c.pending
    c.pending = 0
    count
}

/** Perform one extra step, including while paused, without consuming time. */
def (c: Clock) step(tick: () -> void) -> void {
    assert !c.busy, "cannot reenter clock"
    c.busy = true
    tick()
    c.ticks++
    c.busy = false;
}

/** Accumulate elapsed time once per presentation turn. Deliver at most
max_steps callbacks, keeping the rest for a later advance (even with zero
elapsed time). Pausing in a callback stops further ticks immediately. */
def (c: Clock) advance(elapsed_us: long, tick: () -> void) -> long {
    assert !c.busy && elapsed_us >= 0, "reentrant clock or negative time"
    if c.paused { return 0 }
    // Keep integral phase across frame boundaries, including at 60 Hz. Split
    // before multiplying so even a very long suspend fits in a signed long.
    let rate = c.hz * c.rate
    let partial = c.phase + (elapsed_us % TICK) * rate
    let due = (elapsed_us / TICK) * rate + partial / TICK
    assert c.pending <= 0x7fffffffffffffff - due, "simulation backlog overflow"
    c.phase = partial % TICK
    c.pending += due
    let steps = 0
    while steps < c.max_steps && c.pending > 0 && !c.paused {
        c.pending--
        c.step(tick)
        steps++
    }
    steps
}
