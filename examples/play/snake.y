// Snake on the whole terminal. Arrow keys or WASD to steer, q to quit.
import std.random;
import std.tui as t;

type Cell = { row: long, col: long };

if !t.raw_mode() { println("This one needs a terminal."); exit(1) }
defer t.restore();
t.enter_screen();
defer t.leave_screen();

let size = t.size();
let rows = min(size.rows, 40);
let cols = min(size.cols, 120) / 2;     // a cell is two characters wide
let s = t.new(rows, cols * 2);
let rng = random.seeded(time_us());
let bg = t.rgb(8, 12, 16);

let snake: [Cell] = [{ row: rows / 2, col: cols / 2 }];
let grow = 4;
let dr = 0;
let dc = 1;
let score = 0;
let alive = true;

def on_snake(r: long, c: long) -> bool {
    for p in snake { if p.row == r && p.col == c { return true } }
    false
}
def new_food() -> Cell {
    let f: Cell = { row: 0, col: 0 };
    while f.row == 0 || on_snake(f.row, f.col) {
        f = { row: random.range(rng, 1, rows - 1), col: random.range(rng, 0, cols - 1) };
    }
    f
}
def block(p: Cell, color: long) { t.text(s, p.row, p.col * 2, "  ", color, color) }
def turn(r: long, c: long) { if r != -dr || c != -dc { dr = r; dc = c; } }

let food = new_food();
let quit = false;
while !quit {
    let k = t.read_key_timeout(90);
    if k == 'q' || k == t.KEY_ESC { quit = true }
    else if k == t.KEY_UP || k == 'w' { turn(-1, 0) }
    else if k == t.KEY_DOWN || k == 's' { turn(1, 0) }
    else if k == t.KEY_LEFT || k == 'a' { turn(0, -1) }
    else if k == t.KEY_RIGHT || k == 'd' { turn(0, 1) }
    if alive {
        let head = snake[len(snake) - 1];
        let r = head.row + dr;
        let c = mod(head.col + dc, cols);
        if r < 1 || r >= rows || on_snake(r, c) { alive = false }
        else {
            snake += { row: r, col: c };
            if r == food.row && c == food.col { score++; grow += 3; food = new_food() }
            if grow > 0 { grow-- } else { snake.remove(0); }
        }
    }
    t.clear(s, bg);
    t.text(s, 0, 0, f" score {score}" + (alive ? "" : "   crashed: press q"), t.rgb(230, 230, 230), t.rgb(30, 60, 90));
    block(food, t.rgb(230, 80, 60));
    for i in 0..len(snake) { block(snake[i], t.rgb(40, 110 + i * 130 / len(snake), 90)) }
    t.flush_diff(s);
}
