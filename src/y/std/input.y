// Raw window events remain with the caller. Actions<T> in input.generic.y
// groups digital sources by action without owning a window or a clock.
import std.window;
import std.spatial;

export {
    Event, Axis2, Binding, key, button, Action, bind, unbind, feed, release_all, clear_edges
};

type Event = window.Event
type Axis2 = spatial.Vec2

/** A virtual key or pointer button. Create with key() or button(). */
type Binding = value { kind: long, code: long, mods: long }

/** Match a virtual key. Omit mods to ignore modifiers, or pass an exact
mask (0 for unmodified). Only the initial key-down tests the mask. */
def key(code: long, mods = -1) -> Binding {
    { kind: window.KEY, code, mods }
}

/** Match a pointer button such as window.LEFT. */
def button(code: long) -> Binding {
    { kind: window.BUTTON, code, mods: -1 }
}

type Source = { binding: Binding, down: bool }

/** A single digital action. Treat its fields as read-only. For a set of
named actions, use new input.Actions<YourEnum>(). */
type Action = { sources: [Source], held: bool, just_pressed: bool, just_released: bool }
def new Action() {
    { sources: [], held: false, just_pressed: false, just_released: false }
}

def transition(a: Action, down: bool) -> void {
    if down == a.held { return; }
    a.held = down
    if down { a.just_pressed = true } else { a.just_released = true }
}

/** Add another source. Binding the same source twice has no effect. */
def (a: Action) bind(binding: Binding) -> void {
    for s in a.sources { if s.binding == binding { return; } }
    a.sources += { binding, down: false }
}

/** Remove one binding, or all of them if omitted. Removing the last
active source releases the action. */
def (a: Action) unbind(binding?: Binding) -> void {
    if let some(b) = binding {
        for i in 0..len(a.sources) {
            if a.sources[i].binding == b {
                a.sources.remove(i)
                break
            }
        }
        for s in a.sources { if s.down { return; } }
    } else { a.sources = [] }
    transition(a, false)
}

/** Release all sources, keeping bindings and pending edges. */
def (a: Action) release_all() -> void {
    for s in a.sources { s.down = false }
    transition(a, false)
}

/** Clear both edge flags without changing held state. */
def (a: Action) clear_edges() -> void {
    a.just_pressed = false
    a.just_released = false
}

/** Apply a raw event. Consumed presses cannot start an action, but even
consumed releases and focus loss end it. Text is never interpreted as keys. */
def (a: Action) feed(e: Event, consumed = false) -> void {
    if (e.kind == window.FOCUS && !e.a) || (e.kind == window.SUSPEND && e.a) || e.kind == window.CLOSE {
        a.release_all()
        return;
    }
    let keyboard = e.kind == window.KEY
    if !keyboard && e.kind != window.BUTTON { return; }
    let down = keyboard ? e.b != 0 : e.d != 0
    if down && (consumed || (keyboard && e.d != 0)) { return; }
    let code = keyboard ? e.a : e.c
    if code <= 0 { return; }
    let held = false
    for s in a.sources {
        let b = s.binding
        if b.kind == e.kind && b.code == code && (!down || b.mods == -1 || b.mods == e.c) {
            s.down = down
        }
        if s.down { held = true }
    }
    transition(a, held)
}
