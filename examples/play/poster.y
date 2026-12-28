// Draws a picture and saves it. Files the program writes show up beside
// its output, where you can look at them or download them.
import std.draw;
import std.fs;
import std.img;
import std.math;

let im = img.create(480, 300);
im.gradient_v(0, 0, 480, 300, 0x1b2a49ff, 0xe8825aff);
im.fill_circle(350, 170, 52, 0xffd9a0ff);

// Three ridges, each nearer and darker.
for layer in 0..3 {
    let shade = [0x5a4a78ff, 0x3a3560ff, 0x1a1c3aff][layer];
    for x in 0..480 {
        let f = x as float;
        let l = layer as float;
        let y = 180.0 + l * 34.0 + math.sin(f / (70.0 - l * 14.0) + l * 2.0) * 22.0 + math.sin(f / 17.0 + l) * 6.0;
        im.line(x, y as long, x, 299, shade)
    }
}

println("sunset.png: ", im.save("sunset.png") is Ok<void> ? "saved" : "failed")
fs.write_text("notes.txt", f"{im.w} x {im.h}, {len(im.encode_png())} bytes as PNG\n");
