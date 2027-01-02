/** A separate set of bindings and button states per player or window.
Use a fieldless enum for T. Treat the states map as read-only. */
type Actions<T> = { states: { T => input.Action } }

def new Actions<T>() { { states: {} } }

/** Add a key or button to the action. Multiple sources act as a single button. */
def (m: Actions<T>) bind(action: T, binding: input.Binding) -> void {
    if !(action in m.states) { m.states[action] = new input.Action() }
    m.states[action]!.bind(binding)
}

/** Remove one binding or all of them. Release on loss of the last active source. */
def (m: Actions<T>) unbind(action: T, binding?: input.Binding) -> void {
    if let some(a) = m.states[action] {
        if let some(b) = binding { a.unbind(b) } else { a.unbind() }
    }
}

/** Replace all sources. The new binding takes effect on the next press. */
def (m: Actions<T>) rebind(action: T, binding: input.Binding) -> void {
    m.unbind(action)
    m.bind(action, binding)
}

/** Feed one window event in delivery order. Set consumed for events taken
by UI: presses are suppressed, but releases and focus loss still apply. */
def (m: Actions<T>) feed(e: input.Event, consumed = false) -> void {
    for _, a in m.states { a.feed(e, consumed) }
}

/** Stop all held actions, e.g. when opening a modal dialog. */
def (m: Actions<T>) release_all() -> void {
    for _, a in m.states { a.release_all() }
}

/** Clear pending presses and releases after sampling a tick. */
def (m: Actions<T>) clear_edges() -> void {
    for _, a in m.states { a.clear_edges() }
}

/** True while any source for this action is down. */
def (m: Actions<T>) held(action: T) -> bool {
    action in m.states && m.states[action]!.held
}

/** Has the action become held since clear_edges()? Does not consume it. */
def (m: Actions<T>) just_pressed(action: T) -> bool {
    action in m.states && m.states[action]!.just_pressed
}

/** Has the last held source been released since clear_edges()? */
def (m: Actions<T>) just_released(action: T) -> bool {
    action in m.states && m.states[action]!.just_released
}

/** Digital axis: -1, 0 or 1. Opposing actions cancel. */
def (m: Actions<T>) axis(negative: T, positive: T) -> float {
    (m.held(positive) ? 1.0 : 0.0) - (m.held(negative) ? 1.0 : 0.0)
}

/** Two digital axes as a spatial.Vec2. Right and down are positive. */
def (m: Actions<T>) axis2(left: T, right: T, up: T, down: T) -> input.Axis2 {
    { x: m.axis(left, right), y: m.axis(up, down) }
}
