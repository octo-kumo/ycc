type Row = View[long; 1];
type Holder = { row: Row };
def get(xs: [long], i: long) -> Row {
    let rows = try xs.view([3, 4]) catch { _ => {exit(1);} };
    rows[i]
}
def clo(xs: [long]) -> () -> long {
    let row = get(xs, 2);
    () => row[3]
}
def rec(xs: [long]) -> Holder {
    {row: get(xs,1)}
}
def many(xs: [long]) -> [Row] {
    let out: [Row] = [];
    for i in 0..30 { out += get(xs, i % 3); }
    out
}
let xs = range(12);
let f = clo(xs);
let h = rec(xs);
let a = many(xs);
println(f(), " ", h.row[1], " ", a[29][3]);
let b = [a[2], a[1]];
let c = [a[0]; 3];
println(b[0][1], " ", b[1][1], " ", c[2][2]);
let saved = a[1];
a[1] = a[2];
xs[11] = 123;
println(f(), " ", saved[3], " ", a[1][3]);
h.row = a[2];
println(h.row[3]);
let count = 0;
for i, row in a { count += row[0]; }
println(count);
