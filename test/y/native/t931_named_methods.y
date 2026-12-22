type Canvas = { value: long };
let canvas: Canvas = { value: 0 };
let trace = 0;
def get_canvas() -> Canvas {
    trace = 10 * trace + 1;
    canvas
};
def mark(n: long) -> long {
    trace = 10 * trace + n;
    n
};
def (c: Canvas) resize(w: long, h: long, scale = 2, smooth = true) -> void {
    c.value = (10 * w + h) * scale;
    if (smooth) { c.value++; };
};
get_canvas().resize(h: mark(2), w: mark(3), smooth: false);
println(trace);
println(canvas.value);
canvas.resize(6, 4, smooth: true);
println(canvas.value);
