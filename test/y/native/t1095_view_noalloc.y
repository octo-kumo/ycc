// Neither a returned shape error nor an escaping success requires a box.
def reshape(xs: [long], width: long) noalloc -> Result<View[long; 2], ShapeError> {
    xs.view([-1, width])
}
def exercise(xs: [long], n: long) noalloc -> long {
    let sum = 0;
    for i in 0..n {
        let a = try reshape(xs, 4) catch { _ => { return -1; } };
        let b = try a.view([2, 2, -1]) catch { _ => { return -2; } };
        let c = try b[1].view([1, -1]) catch { _ => { return -3; } };
        sum += c[0][3];
        let invalid = try reshape(xs, 3) catch { ShapeError e => { sum += e.code; continue; } };
        return invalid.length;
    }
    sum
}
let xs = range(8);
let start = heap_used();
let sum = exercise(xs, 5000);
let end = heap_used();
println(sum, " ", start == end);

let calls = 0
def dimension(n: long) noalloc -> long { calls = calls * 10 + n; n }
def repeated(xs: [long]) noalloc -> Result<View[long; 3], ShapeError> {
    xs.view([dimension(2); 3])
}
def ordered(xs: [long]) noalloc -> Result<View[long; 3], ShapeError> {
    xs.view([dimension(2), dimension(1), dimension(4)])
}
let cube = try repeated(xs) catch _ => { exit(1) }
let rect = try ordered(xs) catch _ => { exit(2) }
println(calls, " ", cube[1][1][1], " ", rect[1][0][3])
