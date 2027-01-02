// Raw single-precision values, without a widening conversion on input or output.
def single(word: u32) -> f32 {
    let words: [u32; 1] = [word]
    let p: *f32 = ptr_from(ptr_addr(&words[0]));
    *p
}
def bits(x: f32) -> long {
    let xs: [f32; 1] = [x]
    let p: *u32 = ptr_from(ptr_addr(&xs[0]));
    *p as long
}

def chain(a: f32, b: f32, c: f32, d: f32) -> f32 { ((a - b) * c + d) / 4f }
def ratio(a: f32, b: f32, c: f32, d: f32) -> f32 { a / b - c / d + b * c }
def dot(a: float, b: float, c: float, d: float) -> float { a * b - c * d + b * d }
def mixed(a: float, b: float, c: float, d: float) -> float {
    let x = a as f32
    let y = b as f32
    let z = c as f32
    x as float * b + y as float * d - z as float
}
def finite(x: f32, y: f32) -> bool { (x - x) + (y - y) == 0f }

assert chain(9f, 2f, 3f, 1f) == 5.5f
assert ratio(16f, 4f, 6f, 3f) == 26f
assert dot(16.0, 4.0, 6.0, 3.0) == 58.0
assert mixed(16777217.0, 2.0, 16777219.0, 3.0) == 16777218.0
assert bits(chain(single(0x80000000), 0f, 3f, single(0x80000000))) == 0x80000000
assert bits(chain(single(4), 0f, 1f, 0f)) == 1
let q = single(0x7fc01234)
let s = single(0x7f805678)
assert bits(ratio(q, 1f, s, 1f)) == 0x7fc01234
assert bits(ratio(s, 1f, q, 1f)) == 0x7fc05678
assert finite(1f, -7f) && !finite(q, 0f) && !finite(1f, single(0x7f800000))
println("ok")
