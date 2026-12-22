// flags: --gc=never
// expect-error: lifetime: cannot prove reclamation for the call to 'make'
// A call writes through an alias. Its result outlives both calls.
def fill(rows: [[long]], i: long) -> void { rows += [i] }
def make(i: long) -> [long] {
    let rows: [[long]] = [];
    let alias = rows;
    fill(alias, i);
    rows[0]
}
let kept: [[long]] = [];
for i in 0..3 { kept += make(i) }
println(kept)
