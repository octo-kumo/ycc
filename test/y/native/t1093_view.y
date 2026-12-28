def make(xs: [long], w: long) -> Result<View[long; 2], ShapeError> {
    xs.view([-1, w])
}

def code(xs: [long], a: long, b: long) -> long {
    let v = try xs.view([a, b]) catch { ShapeError e => { return e.code; } };
    len(v)
}

let empty: [long] = [];
println(code(empty, 0, -1), " ", code(empty, -2, 4), " ", code(empty, 0, 4), " ", code(empty, -1, 5));
let xs = range(30);
println(code(xs, -1, -1), " ", code(xs, 2, 3), " ", code(xs, 9223372036854775807, 2));
let dims: [long; 3] = [2, -1, 5];
let a = try xs.view(dims) catch { _ => { exit(1); } };
let b = try a[1].view([5, 3]) catch { _ => { exit(2); } };
let c = try make(xs, 5) catch { _ => { exit(3); } };
a[1][2][4] = 77;
c[0][2]++;
let sum = 0;
for row in c { for x in row { sum += x; } }
println(c.length, " ", len(a[0]), " ", b[4][2], " ", c.clamped(10, 9), " ", c.at(-1, 4, -1), " ", c.at(0, 2, -1));
println(sum, " ", xs[29]);
for i in 0..1000 { xs += i; }
xs[0] = 999;
b[0][0] = 88;
println(c[0][0], " ", xs[15], " ", a.length);
while len(xs) > 1 { xs.pop(); }
println(c[0][0]);
for i in 1..30 { xs += i; }
println(a[1][2][4]);
let bytes0 = b"abcd";
let bytes2 = try bytes0.view([2, 2]) catch { _ => { exit(4); } };
bytes2[1][0] = 'Z';
println(from_bytes(bytes0));
match xs.view([1, 2, 3, 1, 5]) {
    Ok<View[long; 5]> {value} => println(value[0][1][2][0][4]),
    Err<ShapeError> {error} => println(error.code)
}
