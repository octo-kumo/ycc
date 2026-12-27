// flags: --gc=never
// Each initializer runs exactly once, including the unused middle element.
let trace = 0
def mark(x: long) -> long { trace = 10 * trace + x; x }
let out: [long] = []
for i in 1..4 {
    let triple = [mark(i), mark(i + 1), mark(i + 2)]
    out += triple[2]
    out += triple[0] + triple[0]
}
println(trace)
println(out)

// The scratch array dies before either append. Both numbers stay in scope.
def collect(dst: [long], i: long) -> void {
    let row = [i; 4096]
    let a = row[25]
    if i == 1 { return; }
    const b = row[42] + 10
    dst += b
    dst += a
}
for i in 0..3 { collect(out, i) }
println(out)

// A caller-owned record survives argument evaluation and the scratch release.
type Sink = { values: [long] }
def send(s: Sink, x: long) -> void { s.values += x }
let sink: Sink = { values: [] }
for i in 0..4 {
    let tmp = [i; 4096]
    send(sink, tmp[42])
}
println(sink.values)
