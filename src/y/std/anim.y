// Scalar motion on caller-supplied time. No global clock or retained targets.
import std.math;

export {
    Ease, ease, Timeline, then, hold, sample,
    Channel, active, reduced_motion, tween, follow, play, spring, step,
    cancel, finish, take_completed
};

enum Ease { Linear, Smooth, InQuad, OutQuad, OutCubic, InOutCubic }

/** Map normalized progress to a weight. Clamp before applying the curve. */
def ease(t: float, curve = Ease.Smooth) -> float {
    if t <= 0 { return 0.0 }
    if t >= 1 { return 1.0 }
    let u = 1.0 - t
    match curve {
        Linear => t,
        Smooth => t * t * (3 - 2 * t),
        InQuad => t * t,
        OutQuad => 1 - u * u,
        OutCubic => 1 - u * u * u,
        InOutCubic => t < 0.5 ? 4 * t * t * t : 1 - 4 * u * u * u
    }
}

def between(a: float, b: float, elapsed: long, duration: long, curve: Ease) -> float {
    if a == b || elapsed == 0 { return a }
    if elapsed == duration { return b }
    let t = ease((elapsed as float) / (duration as float), curve)
    a * (1 - t) + b * t
}

type Segment = { end_us: long, target: float, curve: Ease }

/** Append-only keyframes, shared across independent playbacks. Read duration_us
but change the timeline only through then and hold. */
type Timeline = { initial: float, segments: [Segment], duration_us: long, target: float }
def new Timeline(initial: float) {
    { initial, segments: [], duration_us: 0, target: initial }
}

/** Append a transition and return the same timeline. */
def (t: Timeline) then(target: float, duration_us: long, curve = Ease.Smooth) -> Timeline {
    assert duration_us > 0 && duration_us <= math.LONG_MAX - t.duration_us, "invalid timeline duration"
    t.duration_us += duration_us
    t.target = target
    t.segments += { end_us: t.duration_us, target, curve }
    t
}

/** Stay at the preceding value for this many microseconds. */
def (t: Timeline) hold(duration_us: long) -> Timeline { t.then(t.target, duration_us) }

/** Sample without advancing a channel. Clamp to the endpoints, or wrap
nonnegative time at the exact end of a nonempty loop. */
def (t: Timeline) sample(elapsed_us: long, loop = false) -> float {
    if elapsed_us <= 0 || t.duration_us == 0 { return t.initial }
    let time = loop ? elapsed_us % t.duration_us : elapsed_us
    if time >= t.duration_us { return t.target }
    // Find the first segment ending at or after time, even across long stalls.
    let lo = 0
    let hi = len(t.segments) - 1
    while lo < hi {
        let mid = lo + (hi - lo) / 2
        if t.segments[mid].end_us < time { lo = mid + 1 } else { hi = mid }
    }
    let s = t.segments[lo]
    let start = lo == 0 ? 0 : t.segments[lo - 1].end_us
    let a = lo == 0 ? t.initial : t.segments[lo - 1].target
    between(a, s.target, time - start, s.end_us - start, s.curve)
}

enum Motion { Idle, Tween, Sequence, Spring }

/** One scalar with a single writer. Read value, active and spring velocity;
set paused or reduced_motion. Use methods to change the motion. */
type Channel = {
    value: float, paused: bool, reduced: bool, completed: bool, motion: Motion,
    initial: float, target: float, elapsed_us: long, duration_us: long,
    curve: Ease, track: Timeline?, loop: bool,
    velocity: float, omega: float, damping: float
}
def new Channel(initial = 0.0) {
    { value: initial, paused: false, reduced: false, completed: false, motion: Motion.Idle,
        initial, target: initial, elapsed_us: 0, duration_us: 0,
        curve: Ease.Smooth, track: none, loop: false,
        velocity: 0.0, omega: 0.0, damping: 0.0 }
}
def (c: Channel) get active() -> bool { c.motion != Motion.Idle }

/** Interrupt playback at its current value without reporting completion. */
def (c: Channel) cancel() -> void {
    c.motion = Motion.Idle
    c.track = none
    c.velocity = 0.0;
}

/** Snap an active motion to its final target, including a loop's last key. */
def (c: Channel) finish() -> void {
    if !c.active { return; }
    c.value = c.target
    c.cancel()
    c.completed = true;
}

/** Report completion once. Starting a new motion clears any unread edge. */
def (c: Channel) take_completed() -> bool {
    let done = c.completed
    c.completed = false
    done
}

/** Finish immediately while enabled, even if paused. Local to this channel. */
def (c: Channel) get reduced_motion() -> bool { c.reduced }
def (c: Channel) set reduced_motion(on: bool) -> void {
    c.reduced = on
    if on { c.finish() }
}

def start(c: Channel, motion: Motion, target: float) -> void {
    c.cancel()
    c.completed = false
    c.motion = motion
    c.target = target
    c.elapsed_us = 0
    c.loop = false;
}

/** Replace any motion with a one-shot transition from the current value. */
def (c: Channel) tween(target: float, duration_us: long, curve = Ease.Smooth) -> void {
    assert duration_us >= 0, "negative tween duration"
    start(c, Motion.Tween, target)
    c.initial = c.value
    c.duration_us = duration_us
    c.curve = curve
    if duration_us == 0 || c.reduced { c.finish() }
}

/** Like tween, but repeating the current tween destination or requesting
an idle channel's current value does nothing. */
def (c: Channel) follow(target: float, duration_us: long, curve = Ease.Smooth) -> void {
    if c.motion == Motion.Tween && c.target == target { return; }
    if !c.active && c.value == target { return; }
    c.tween(target, duration_us, curve)
}

/** Start at the first value. Capture the current end so appending more
segments cannot change an already playing sequence. */
def (c: Channel) play(timeline: Timeline, loop = false) -> void {
    start(c, Motion.Sequence, timeline.target)
    c.value = timeline.initial
    c.duration_us = timeline.duration_us
    c.track = some(timeline)
    c.loop = loop
    if c.duration_us == 0 || c.reduced { c.finish() }
}

/** Retarget a damped spring without losing velocity. Supply velocity in
units/second to launch a bounce instead. Damping 1 is critically damped. */
def (c: Channel) spring(target: float, hz = 4.0, damping = 0.65, velocity?: float) -> void {
    assert hz >= 0.001 && hz <= 1000 && damping > 0 && damping <= 1, "invalid spring settings"
    let speed = velocity ?? c.velocity
    if !c.active && c.value == target && speed == 0 { return; }
    start(c, Motion.Spring, target)
    c.velocity = speed
    c.omega = math.tau * hz
    c.damping = damping
    if c.reduced || (c.value == target && speed == 0) { c.finish() }
}

def advance_spring(c: Channel, elapsed_us: long) -> void {
    // Exact oscillator update in normalized time. With x = displacement,
    // v = velocity / omega, dx/du = v and dv/du = -x - 2*damping*v.
    let u = c.omega * ((elapsed_us as float) / 1000000.0)
    let d = c.damping
    let decay = math.exp(-d * u)
    let r = math.sqrt((1 - d) * (1 + d))
    let cosine = decay * math.cos(r * u)
    let sine = decay * (r == 0 ? u : math.sin(r * u) / r)
    let x = c.value - c.target
    let v = c.velocity / c.omega
    let next_x = cosine * x + sine * (v + d * x)
    let next_v = cosine * v - sine * (x + d * v)
    // Energy decreases monotonically. Crossing the target isn't settling.
    if next_x * next_x + next_v * next_v <= 1e-10 { c.finish(); return; }
    c.value = c.target + next_x
    c.velocity = c.omega * next_v;
}

/** Advance by nonnegative microseconds and return the current value. */
def (c: Channel) step(elapsed_us: long) -> float {
    assert elapsed_us >= 0, "negative animation step"
    if !c.active || c.paused || elapsed_us == 0 { return c.value }
    if c.motion == Motion.Spring {
        advance_spring(c, elapsed_us)
        return c.value
    }
    // Compare before adding to avoid overflow, even for multi-cycle stalls.
    let left = c.duration_us - c.elapsed_us
    if elapsed_us < left {
        c.elapsed_us += elapsed_us
    } else if c.loop {
        c.elapsed_us = (elapsed_us - left) % c.duration_us
    } else {
        c.finish()
        return c.value
    }
    if c.motion == Motion.Tween {
        c.value = between(c.initial, c.target, c.elapsed_us, c.duration_us, c.curve)
    } else {
        c.value = c.track!.sample(c.elapsed_us)
    }
    c.value
}
