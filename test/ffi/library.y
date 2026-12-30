import std.ffi;

type Pair = packed { first: i8, second: float };
type Wide = packed { a: i16, b: float, c: i64 };
type Point = packed { x: f32, y: f32, z: f32 };
type Parcel = packed { tag: byte, p: Point, data: [i16; 3], size: u64 };

let counter = 40;
let items = new ffi.Handles<str>();

def helper(n: long) -> long { n + 1 }

// Deliberately out of lexical order. Only the quoted names are public.
cabi "next_value" def tick() -> i64 {
    counter = helper(counter);
    counter
}

cabi "arithmetic" def calc(a: i64, b: i64) -> i64 { a + b }

cabi "widths" def widths(a: i8, b: i16, c: i32, d: u16, e: u32, f: byte, g: i8, h: i64) -> i64 {
    a + b + c + d + e + f + g + h
}

cabi "mix" def mix(a: float, b: i64, c: float, d: i64, e: float, f: float, g: float,
    h: float, i: float, j: float, k: float) -> float {
    a + b as float + c + d as float + e + f + g + h + i + j + k
}

cabi "flip" def flip(x: bool) -> bool { !x }

cabi "half" def half(x: f32) -> f32 { x / 2.0f }

cabi "pair" def pair(p: Pair) -> Pair {
    p.first = (p.first + 1) as i8;
    p.second = p.second + 42.25;
    p
}

cabi "wide" def wide(p: Wide, n: long) -> Wide {
    p.c = p.c + n;
    p
}

cabi "point" def point(p: Point) -> Point { p }

cabi "parcel" def parcel(a: Parcel) -> Parcel {
    *(a.data + 2) = (*a.data + a.tag) as i16;
    a.p.y = a.p.z;
    a.size += 1;
    a
}

cabi "set_bytes" def fill(p: *byte, n: long) -> void {
    for i in 0..n { *(p + i) = 7 }
}

cabi "create_item" def create(n: i64) -> i64 { items.add("item:" + n as str) }

cabi "item_length" def size(id: i64) -> i64 {
    if let some(item) = items.get(id) { return len(item) };
    -1
}

cabi "drop_item" def drop(id: i64) -> bool { items.remove(id) }
