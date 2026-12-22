import std.img;
import std.draw;

let canvas = img.new_image(4, 4);
let red = 0xff0000ff;
let blue = 0x0000ffff;
canvas.gradient_v(0, -1, 1, 3, red, blue);
canvas.gradient_h(0, 3, 3, 1, blue, red);
println(canvas.pixel(0, 0) == 0x80007fff && canvas.pixel(0, 1) == blue && canvas.pixel(0, 2) == 0);
println(canvas.pixel(0, 3) == blue && canvas.pixel(1, 3) == 0x7f0080ff && canvas.pixel(2, 3) == red);
canvas.gradient_h(0, 3, 3, 1, 0xff000000, red);
println(canvas.pixel(0, 3) == blue && canvas.pixel(1, 3) == 0xbf0040ff && canvas.pixel(2, 3) == red);
canvas.gradient_v(2, 0, 2, 1, red, blue);
println(canvas.pixel(3, 0) == red && canvas.pixel(3, 1) == 0);

// Only the alpha channel distinguishes the barrier; diagonal contact is not connected.
canvas.fill(0);
canvas.set_pixel(1, 0, 1);
canvas.set_pixel(0, 1, 1);
let box: draw.Bounds = { x: 0, y: 0, w: 0, h: 0 };
println(canvas.flood_fill(0, 0, red, box) == 1 && box.w == 1 && box.h == 1);
let half = 0xff000080;
println(canvas.flood_fill(3, 3, half, box) == 13 && box.w == 4 && box.h == 4);
println(canvas.pixel(1, 1) == half && canvas.pixel(1, 0) == 1 && canvas.pixel(0, 0) == red);
println(canvas.flood_fill(0, 0, half, box) == 0 && box.w == 0 && box.h == 0);
println(canvas.flood_fill(0, 1, 0) == 0 && canvas.flood_fill(-1, 1, blue) == 0);
canvas.fill(0);
canvas.fill_rect(1, 2, 2, 3, blue);
println(canvas.flood_fill(2, 2, red, box) == 4 && box.x == 1 && box.y == 2 && box.w == 2 && box.h == 2);
