# std.input — Bind controls to actions

Give each player or window its own `Actions` map. Feed it [window events](std-window.md) in delivery order. The map never polls a window, changes the raw event or advances a clock.

## Fire with Space or a click

Use an enum without fields as the action type. Here a simulated window delivers both presses, then a release of Space. The mouse still holds the action down.

```y,runnable
import std.input;
import std.window;

enum Command { Fire, Save }

def demo() -> Result<void, window.Error> {
    let keys = new input.Actions<Command>()
    keys.bind(Command.Fire, input.key(32))
    keys.bind(Command.Fire, input.button(window.LEFT))
    keys.bind(Command.Save, input.key('S', window.CTRL))

    let w = try window.headless(320, 200)
    defer w.close()
    assert w.send(window.KEY, 32, 1)
    assert w.send(window.BUTTON, 80, 40, window.LEFT, 1)
    assert w.send(window.KEY, 32, 0)
    assert window.poll()
    for e in w.events {
        keys.feed(e)
        if e.kind == window.BUTTON { println(e.a, ",", e.b) }
    }
    assert keys.just_pressed(Command.Fire) && keys.held(Command.Fire)
    keys.clear_edges()
    assert keys.held(Command.Fire) && !keys.just_pressed(Command.Fire)
    keys.rebind(Command.Fire, input.key('F'))
    assert keys.just_released(Command.Fire) && !keys.held(Command.Fire)
}
if let { error: e } = demo() { eprintln(e.message); exit(1) }
```

```output
80,40
```

- `bind` adds a source; adding the same binding again does nothing. `unbind(action, binding)` removes one source. `unbind(action)` removes them all. `rebind(action, binding)` replaces them all; the new binding waits for a fresh press. Removing the last active source releases the action.
- `key('S')` uses the virtual key for S **with any modifiers**. `key('S', 0)` requires no modifiers. Combine `window.CTRL`, `SHIFT`, `ALT` and `SUPER` with `|` for an exact mask. Only the initial key-down checks the mask: releasing Ctrl first does not prevent S-up from ending the action. Key repeats do not fire actions.
- `button` takes a button such as `window.LEFT`, `window.MIDDLE` or `window.RIGHT`. Use the raw event for pointer coordinates, movement, wheel deltas and committed `TEXT`. Do not infer typed characters from virtual keys.

## Sample a tick, not a redraw

A quick tap can start and finish between [simulation ticks](std-game.md). Read the edge flags as often as needed, then call `clear_edges()` at the end of each tick. If a frame runs no ticks, leave the flags alone. If it runs three, only the first sees the tap. Multiple presses of the same action before a tick coalesce; use raw events if you need their order or count.

```y,runnable
import std.input;
import std.window;

enum Move { Left, Right, Up, Down }
let keys = new input.Actions<Move>()
keys.bind(Move.Left, input.key('A'))
keys.bind(Move.Right, input.key('D'))
keys.bind(Move.Up, input.key('W'))
keys.bind(Move.Down, input.key('S'))
keys.feed({ kind: window.KEY, a: 'W', b: 1, c: window.SHIFT, d: 0 })
keys.feed({ kind: window.KEY, a: 'D', b: 1, c: 0, d: 0 })
keys.feed({ kind: window.KEY, a: 'D', b: 0, c: 0, d: 0 })
let motion = keys.axis2(Move.Left, Move.Right, Move.Up, Move.Down)
assert motion.x == 0 && motion.y == -1
assert keys.just_pressed(Move.Right) && keys.just_released(Move.Right)
keys.clear_edges()
assert keys.axis(Move.Up, Move.Down) == -1
```

`axis(negative, positive)` returns −1, 0 or 1. Opposites cancel. `axis2` returns a [spatial.Vec2](std-spatial.md) with positive x to the right and positive y down. The two axes are independent: a diagonal is not normalized.

## Let a widget take the event

Pass `keys.feed(e, consumed: true)` for an event handled by a widget instead of skipping the event entirely. This blocks a new press but still processes releases, so opening a text field cannot swallow a key-up. Call `keys.release_all()` to stop current actions when entering a modal state. Losing focus, suspending the window or receiving a close request does that automatically. These releases preserve pending edge flags; call `clear_edges()` as well to discard them.
