import std.img;
import std.draw;

let ink = 0x1259da80;
let a = img.new_image(5, 5);
// Mark a pixel with ! if intersecting stamps blended it multiple times.
def show(im: img.Image, color: long) -> void {
    let y = 0;
    while (y < im.h) {
        let row: [str] = [];
        let x = 0;
        while (x < im.w) {
            let p = im.pixel(x, y);
            row += if (p == 0) { "." } else if (p == color) { "#" } else { "!" };
            x += 1;
        };
        println(join(row, ""));
        y += 1;
    };
    im.fill(0);
};

a.line(-2, -1, 6, 3, ink);
a.line(-100000, 4, 100000, 4, ink);
a.fill_rect(-3, 0, 3, 5, ink);
a.fill_circle(7, 2, 2, ink);
a.fill_triangle(5, 2, 10, 3, 5, 4, ink);
show(a, ink);
a.line(1, 2, 3, 2, width: 3, color: ink);
show(a, ink);
let points: [draw.Point] = [{ x: 1, y: 1 }, { x: 3, y: 1 }, { x: 3, y: 3 }, { x: 1, y: 1 }];
a.polyline(points, ink);
show(a, ink);
a.triangle(1, 1, 3, 1, 3, 3, ink);
show(a, ink);
a.rect(-1, 0, 6, 5, ink, 2);
show(a, ink);
a.circle(2, 2, 2, ink);
show(a, ink);
a.fill_circle(2, 2, 2, ink);
show(a, ink);
a.ellipse(2, 2, 2, 1, ink);
show(a, ink);
a.fill_ellipse(2, 2, 2, 1, ink);
show(a, ink);
a.fill_triangle(0, 4, 2, 0, 4, 4, ink);
let one = a.copy();
show(a, ink);
a.fill_triangle(4, 4, 2, 0, 0, 4, ink);
println(one.px == a.px);
a.fill(0);
a.fill_trapezoid(1, 2, 0, 5, 0, 4, ink);
show(a, ink);
a.fill_ellipse(1, 2, 0, 1, ink);
a.fill_circle(3, 2, 0, ink);
a.rect(1, 0, 0, 5, ink);
a.fill_triangle(0, 0, 2, 2, 4, 4, ink);
show(a, ink);
println(draw.in_ellipse(2, 2, 2, 1, 4, 2) && !draw.in_ellipse(2, 2, 2, 1, 4, 3));
