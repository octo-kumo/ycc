// scratch: save both ways, then compare decoded straight RGBA.
import std.img;

let a = img.new_image(3, 2);
a.fill(0xabc12300);
a.set_pixel(1, 1, img.rgba(12, 34, 56, 78));
println(a.pixel(0, 0) == 0xabc12300 && a.pixel(1, 1) == 0x0c22384e);
println(a.set_pixel(3, 1, 0) == 0 && a.pixel(-1, 1) == 0);
let snapshot = a.copy();
let alias = a;
a.fill(0xffffffff);
a.restore(snapshot, -1, 1, 3, 2);
println(alias.pixel(0, 1) == 0xabc12300 && alias.pixel(1, 1) == 0x0c22384e);
println(a.pixel(2, 1) == 0xffffffff && snapshot.pixel(2, 1) == 0xabc12300);
a.restore(snapshot);
println(a.px == snapshot.px && alias.px == snapshot.px);
let crop = a.crop(1, 1, 3, 2);
println(crop.pixel(0, 0) == 0x0c22384e && crop.pixel(2, 1) == 0);
let large = crop.resize(6, 4, smooth: false);
println(large.w == 6 && large.h == 4 && large.pixel(1, 1) == 0x0c22384e);
let smooth = a.resize(1, 1);
println(smooth.pixel(0, 0) == 0x5c722e27);
println(a.save("method.png") && img.save("function.png", a) && !a.save("unknown.bad"));
println(img.load("method.png")!.px == snapshot.px && img.load("function.png")!.px == snapshot.px);
