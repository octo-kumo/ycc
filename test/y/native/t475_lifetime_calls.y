// flags: --gc=never
def row(i: long) -> [long] {[i, i + 1] }
def emit(out: [long], value: long) -> void { out += value }
def add(out: [long], i: long) -> void {
    let tmp = row(i);
    if i == 1 { return; }
    emit(out, tmp[1]);
    let other = row(i + 10);
    out += other[0]
}
def forward(out: [long], i: long) -> void { add(out, i) }

let out: [long] = [];
let sum = 0;
for i in 0..3 {
    forward(out, i);
    let tmp = row(i);
    sum += tmp[0];
    out += i;
    emit(out, row(i)[1])
}
println(out);
println(sum);

// Named arguments run in source order before the callee grows out.
let trace = 0;
def mark(n: long) -> [long] { trace = 10 * trace + n; [n] }
def pair(out: [long], a: long, b: long) -> void { out += a; out += b }
for i in 1..3 { pair(out, b: mark(i)[0], a: mark(i + 2)[0]) }
println(out);
println(trace)

let odds: [long] = [];
for i in 0..5 {
    if i % 2 == 1 {
        let tmp = row(i);
        emit(odds, tmp[0])
    }
}
println(odds)
