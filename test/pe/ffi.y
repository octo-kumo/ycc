// Also run by the Linux FFI suite, against the same Y library.
import std.ffi;

type Pair = packed { first: i8, second: float };
type Wide = packed { a: i16, b: float, c: i64 };
type Point = packed { x: f32, y: f32, z: f32 };
type Parcel = packed { tag: byte, p: Point, data: [i16; 3], size: u64 };
type Next = () -> i64;
type Add = (i64, i64) -> i64;
type Unary = (i64) -> i64;
type Drop = (i64) -> bool;
type Widths = (i8, i16, i32, u16, u32, byte, i8, i64) -> i64;
type Mix = (float, i64, float, i64, float, float, float, float, float, float, float) -> float;
type PairFn = (Pair) -> Pair;
type WideFn = (Wide, long) -> Wide;
type PointFn = (Point) -> Point;
type ParcelFn = (Parcel) -> Parcel;
type Fill = (*byte, long) -> void;
type Compare = (*byte, *byte) -> i32;
type Sort = (*byte, u64, u64, *byte) -> void;
type Find = (*byte, i32, u64) -> *byte;

def exercise(path: str, runtime: str) -> Result<void, ffi.Error> {
    let lib = try ffi.open(path);
    let next = ffi.bind<Next>(try lib.symbol("next_value"));
    let add = ffi.bind<Add>(try lib.symbol("arithmetic"));
    let widths = ffi.bind<Widths>(try lib.symbol("widths"));
    let mix = ffi.bind<Mix>(try lib.symbol("mix"));
    let pair = ffi.bind<PairFn>(try lib.symbol("pair"));
    let wide = ffi.bind<WideFn>(try lib.symbol("wide"));
    let point = ffi.bind<PointFn>(try lib.symbol("point"));
    let parcel = ffi.bind<ParcelFn>(try lib.symbol("parcel"));
    let fill = ffi.bind<Fill>(try lib.symbol("set_bytes"));
    let create = ffi.bind<Unary>(try lib.symbol("create_item"));
    let size = ffi.bind<Unary>(try lib.symbol("item_length"));
    let drop = ffi.bind<Drop>(try lib.symbol("drop_item"));
    println(next(), ",", next());
    println(widths(-100, -30000, -2147483647, 61000, 3234567890, 202, -1, 5049833212345));
    println(mix(1.0, 2, 3.0, 4, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0, 11.0));
    let p: Pair = { first: -7, second: 0.75 };
    let w: Wide = { a: -30231, b: 4.5, c: 9211031348234 };
    let s: Point = { x: 1.25f, y: 2.5f, z: 3.75f };
    let a = pair(p);
    let b = wide(w, 1);
    let c = point(s);
    println(a.first, ",", a.second, ",", p.first, ",", p.second);
    println(b.a, ",", b.b, ",", b.c);
    println(c.x, ",", c.y, ",", c.z);
    let box: Parcel = { tag: 7, p: { x: s.x, y: s.y, z: s.z }, size: 4250800000 };
    *box.data = -100;
    let result = parcel(box);
    println(result.tag, ",", result.p.y, ",", *(result.data + 2), ",", result.size, ",", box.size);
    let buf: [byte] = [0; 8];
    fill(&buf[0], 7);
    println(buf[6], ",", buf[7]);
    let id = create(123);
    println(size(id), ",", drop(id), ",", size(id), ",", drop(id));

    let crt = try ffi.open(runtime);
    let sort = ffi.bind<Sort>(try crt.symbol("qsort"));
    let find = ffi.bind<Find>(try crt.symbol("memchr"));
    let calls = 0;
    let busy = true;
    let cmp = try ffi.callback<Compare>((x: *byte, y: *byte) => {
        calls++;
        if let { error: e } = crt.close() {
            if e.message != "library is busy" { busy = false }
        } else { busy = false }
        add(*x as long, -(*y as long)) as i32
    });
    let data: [byte] = [7, 1, 4, 3, 2];
    sort(&data[0], len(data) as u64, 1, cmp.address());
    println(calls > 0, ",", busy, ",", data[0], ",", data[2], ",", data[4]);
    let hit = find(&data[0], 4, len(data) as u64);
    let miss = find(&data[0], 6, len(data) as u64);
    println(ptr_addr(hit) == ptr_addr(&data[3]), ",", ptr_addr(miss) == 0);
    try cmp.close();
    println(ptr_addr(cmp.address()) == 0);
    try crt.close();

    if let { error: e } = lib.symbol("helper") { println(e.operation, ": ", len(e.message) > 0) }
    if let { error: e } = lib.symbol("next_value\x00extra") { println(e.message) }
    try lib.close();
    if let { error: e } = lib.symbol("next_value") { println(e.message) }
    if let { error: e } = lib.close() { println(e.message) }
    let fresh = try ffi.open(path);
    let first = ffi.bind<Next>(try fresh.symbol("next_value"));
    println(first());
    try fresh.close();
}

match exercise(argv()[1], argv()[2]) {
    { error: e } => { eprintln(e); exit(1) },
    _ => {}
}
