// scratch: save both ways, then compare decoded straight RGBA.
import std.img;

def must_load(p: str) -> img.Image {
    if let { value: v } = img.load(p) { return v; };
    println("load failed");
    exit(1);
    img.create(0, 0)
};

let a = img.create(3, 2);
a.fill(0x00abc123);
a.set_pixel(1, 1, img.rgba(12, 34, 56, 78));
println(a.pixel(0, 0) == 0x00abc123 && a.pixel(1, 1) == 0x4e0c2238);
a.set_pixel(3, 1, 0);
println(a.pixel(-1, 1) == 0);
let snapshot = a.copy();
let alias = a;
a.fill(0xffffffff);
a.restore(snapshot, -1, 1, 3, 2);
println(alias.pixel(0, 1) == 0x00abc123 && alias.pixel(1, 1) == 0x4e0c2238);
println(a.pixel(2, 1) == 0xffffffff && snapshot.pixel(2, 1) == 0x00abc123);
a.restore(snapshot);
println(a.px == snapshot.px && alias.px == snapshot.px);
let crop = a.crop(1, 1, 3, 2);
println(crop.pixel(0, 0) == 0x4e0c2238 && crop.pixel(2, 1) == 0);
let large = crop.resize(6, 4, smooth: false);
println(large.w == 6 && large.h == 4 && large.pixel(1, 1) == 0x4e0c2238);
let smooth = a.resize(1, 1);
println(smooth.pixel(0, 0) == 0x275c722e);
println(a.save("method.png") is Ok<void> && img.save("function.png", a) is Ok<void> && !(a.save("unknown.bad") is Ok<void>));
println(must_load("method.png").px == snapshot.px && must_load("function.png").px == snapshot.px);
