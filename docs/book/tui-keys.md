# std.tui — Move a Marker with the Keyboard

We want a marker that moves one column at a time. Left and Right move it. A boundary stops it. The letter `q` ends the program. Test the rule and the display separately before handing control of a terminal to the program.

## Define a move

```y,runnable
import std.tui;
def move(x: long, key: long, width: long) -> long {
    if key == tui.KEY_LEFT { return max(0, x - 1) }
    if key == tui.KEY_RIGHT { return min(width - 1, x + 1) }
    x
}
println(move(0, tui.KEY_LEFT, 5))
println(move(0, tui.KEY_RIGHT, 5))
println(move(4, tui.KEY_RIGHT, 5))
```

```output
0
1
4
```

Assume a positive width and a valid starting position. The five possible positions are 0 through 4, not 1 through 5. This function does not read the keyboard or draw. That is why it works as a browser example.

## Replay a short input

```y,runnable
import std.tui;
def move(x: long, key: long, width: long) -> long {
    if key == tui.KEY_LEFT { return max(0, x - 1) }
    if key == tui.KEY_RIGHT { return min(width - 1, x + 1) }
    x
}
let x = 0
for key in [tui.KEY_RIGHT, tui.KEY_RIGHT, tui.KEY_UP, tui.KEY_LEFT] {
    x = move(x, key, 5)
    println(x)
}
```

```output
1
2
2
1
```

The third key has no effect. Try starting at column four and replaying the same sequence. The first two moves should no longer advance. The program's state is just one integer.

## Draw the state

```y,runnable
import std.tui;
def paint(s: tui.Surface, x: long) -> void {
    let paper = tui.grey(16)
    tui.fill(s, '.', tui.grey(96), paper)
    tui.put(s, 0, x, '@', tui.grey(255), paper)
}
let s = tui.new(1, 5)
paint(s, 2)
print(tui.grid_text(s))
paint(s, 1)
print(tui.grid_text(s))
```

```output
..@..
.@...
```

The previous marker disappears because we paint the background on **every** turn. Omitting the fill might leave a trail. Redrawing the logical grid does not require sending every cell to the terminal. A differential flush compares it with the previous frame.

## Check the usable width

```y,runnable
import std.tui;
let surface = tui.new(1, 12)
tui.resize(surface, 1, 4)
let old = 10
let width = tui.cols(surface)
println(width)
println(min(old, width - 1))
```

```output
4
3
```

The surface shrank while the state still named column ten. Clamping brings it to the last visible cell. Always ask about the surface you will actually paint, not just the dimensions the terminal reported. The library limits the size of a surface.

## Give the terminal a turn

Save as `marker.y`. Run it in a real Linux terminal with `ycc run marker.y`. Do not redirect standard input or output. Use the arrow keys; press `q` to leave. This listing is compiled but not launched by the normal book checks.

```y,check
import std.tui;
def move(x: long, key: long, width: long) -> long {
    if key == tui.KEY_LEFT { return max(0, x - 1) }
    if key == tui.KEY_RIGHT { return min(width - 1, x + 1) }
    x
}
def paint(s: tui.Surface, x: long) -> void {
    let paper = tui.grey(16)
    tui.fill(s, '.', tui.grey(96), paper)
    tui.put(s, 0, x, '@', tui.grey(255), paper)
}
def run() -> void {
    if !tui.is_tty(0) || !tui.is_tty(1) { return }
    if !tui.raw_mode() { return }
    defer tui.restore()
    tui.enter_screen()
    defer tui.leave_screen()
    let s = tui.new(1, 12)
    let x = 0
    while true {
        let width = clamp(tui.size().cols, 1, 12)
        if width != tui.cols(s) { tui.resize(s, 1, width) }
        x = min(x, tui.cols(s) - 1)
        paint(s, x)
        tui.end_frame(s)
        let key = tui.read_key()
        if key == 'q' || key == 3 || key == tui.KEY_NONE { break }
        x = move(x, key, tui.cols(s))
    }
}
run()
```

The new part is `run`. The first two tests refuse a nonterminal or a failed mode change. The two deferred calls restore the screen and the input mode, in that order. The surface contains only one row and at most twelve columns. `end_frame` performs a differential flush. `read_key` then waits; this program is idle until input arrives.

A plain letter comes back as its byte. The arrow keys arrive as named codes. In raw mode the program also handles byte 3, the usual Ctrl+C input. A closed input or failed read can give `KEY_NONE`. The blocking reader and the timed reader use that value in different situations: a timeout in a timed loop need not end the program.

**Try it.** Add Home to the movement rule. Test it with the replay before changing the interactive program. Then shrink the terminal below twelve columns and press a key. Why does the width change appear only after input?
