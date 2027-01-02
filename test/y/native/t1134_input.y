import std.input;
import std.window;

enum Move { Left, Right, Up, Down, Fire, Save }

def key(code: long, down = 1, mods = 0, repeat = 0) -> window.Event {
    { kind: window.KEY, a: code, b: down, c: mods, d: repeat }
}
def click(down: long) -> window.Event {
    { kind: window.BUTTON, a: 80, b: 40, c: window.LEFT, d: down }
}

let keys = new input.Actions<Move>()
assert !keys.held(Move.Fire) && !keys.just_pressed(Move.Fire) && !keys.just_released(Move.Fire)
keys.bind(Move.Fire, input.key(32))
keys.bind(Move.Fire, input.key(32))
keys.bind(Move.Fire, input.button(window.LEFT))
keys.feed(key(32), consumed: true)
keys.feed(key(32, repeat: 1))
keys.feed(click(1), consumed: true)
keys.feed({ kind: window.TEXT, a: 32, b: 1, c: 0, d: 0 })
keys.feed({ kind: window.WHEEL, a: 80, b: 40, c: window.LEFT, d: 64 })
assert !keys.just_pressed(Move.Fire) && !keys.held(Move.Fire)

// An action edges on its first press and last release, not per binding.
keys.feed(key(32, mods: window.SHIFT))
assert keys.held(Move.Fire) && keys.just_pressed(Move.Fire)
keys.clear_edges()
keys.feed(key(32))
keys.feed(key(32, repeat: 1))
let raw = click(1)
keys.feed(raw)
assert raw.a == 80 && raw.b == 40 && raw.d == 1
keys.feed(key(32, 0))
assert keys.held(Move.Fire) && !keys.just_pressed(Move.Fire) && !keys.just_released(Move.Fire)
keys.feed(click(0), consumed: true)
assert !keys.held(Move.Fire) && keys.just_released(Move.Fire)
keys.clear_edges()
keys.feed(click(0))
assert !keys.just_released(Move.Fire)

// Exact chord versus unmodified key. Release after Ctrl has already gone up.
keys.bind(Move.Save, input.key(83, window.CTRL))
keys.bind(Move.Down, input.key(83, 0))
keys.feed(key(83, mods: window.CTRL | window.SHIFT))
assert !keys.held(Move.Save) && !keys.held(Move.Down)
keys.feed(key(83, 0))
keys.feed(key(83, mods: window.CTRL))
assert keys.held(Move.Save) && !keys.held(Move.Down)
keys.feed(key(83, 0), consumed: true)
assert !keys.held(Move.Save) && keys.just_pressed(Move.Save) && keys.just_released(Move.Save)
keys.clear_edges()
assert !keys.just_pressed(Move.Save) && !keys.just_released(Move.Save)

keys.bind(Move.Left, input.key(65))
keys.bind(Move.Right, input.key(68))
keys.bind(Move.Up, input.key(87))
keys.feed(key(65))
keys.feed(key(87))
let diagonal = keys.axis2(Move.Left, Move.Right, Move.Up, Move.Down)
assert diagonal.x == -1 && diagonal.y == -1
keys.feed(key(68))
keys.feed(key(83))
assert keys.axis(Move.Left, Move.Right) == 0 && keys.axis(Move.Up, Move.Down) == 0
keys.feed(click(1))
keys.clear_edges()
keys.feed({ kind: window.FOCUS, a: 0, b: 0, c: 0, d: 0 }, consumed: true)
for move in [Move.Left, Move.Right, Move.Up, Move.Down, Move.Fire] {
    assert !keys.held(move) && keys.just_released(move)
}
keys.clear_edges()
keys.feed(key(65, repeat: 1))
assert !keys.held(Move.Left)

// Removing one held binding preserves the others. A duplicate was a no-op.
keys.feed(click(1))
keys.feed(key(32))
keys.clear_edges()
keys.unbind(Move.Fire, input.button(window.LEFT))
assert keys.held(Move.Fire) && !keys.just_released(Move.Fire)
keys.unbind(Move.Fire, input.key(32))
assert !keys.held(Move.Fire) && keys.just_released(Move.Fire)
keys.feed(click(0))
keys.feed(key(32, 0))
keys.bind(Move.Fire, input.key(32))
keys.bind(Move.Fire, input.button(window.LEFT))

// Remapping releases old sources; nothing is held until a fresh down.
keys.feed(click(1))
keys.clear_edges()
keys.rebind(Move.Fire, input.key(70))
assert !keys.held(Move.Fire) && keys.just_released(Move.Fire)
keys.clear_edges()
keys.feed(click(0))
keys.feed(click(1))
keys.feed(key(32))
assert !keys.just_pressed(Move.Fire)
keys.feed(key(70))
assert keys.held(Move.Fire)
keys.unbind(Move.Fire)
assert !keys.held(Move.Fire) && keys.just_released(Move.Fire)
keys.feed(key(70, 0))
keys.clear_edges()
keys.feed(key(70))
assert !keys.just_pressed(Move.Fire)

let second = new input.Actions<Move>()
second.bind(Move.Left, input.key(65))
second.feed(key(65))
assert second.held(Move.Left) && !keys.held(Move.Left)
second.feed({ kind: window.SUSPEND, a: 1, b: 0, c: 0, d: 0 })
assert !second.held(Move.Left) && second.just_released(Move.Left)
second.feed(key(65))
second.release_all()
assert !second.held(Move.Left)
println("input actions ok")
