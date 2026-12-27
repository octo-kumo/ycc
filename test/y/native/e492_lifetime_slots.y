// flags: --gc=never
// expect-error: lifetime: cannot prove reclamation for this allocation
// A borrowed argument cannot carry a newly allocated record to a retaining call.
type Sink = { values: [long] }
let saved: [Sink] = []
def save(s: Sink, n: long) -> void { s.values += n; saved += s }
for i in 0..4 {
    let row = [i, i + 1]
    let sink: Sink = { values: row }
    save(sink, row[1])
}
println(saved)
