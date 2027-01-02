// expect-error: no matching overload of 'add'
type Set = { total: long }
def (s: Set) add(x: long) -> void { s.total += x }
def (s: Set) add(x: str) -> void { s.total += x.length }
let s: Set = { total: 0 }
s.add(true)
