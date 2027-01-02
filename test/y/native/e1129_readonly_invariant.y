// expect-error: cannot discard readonly access
// The reverse check matters: replacement through the mutable outer record
// could otherwise insert a function returning a read-only array.
type Rows = [long]
type Writable = { query: () -> Rows? }
type ReadRows = readonly Rows
type Restricted = { query: () -> ReadRows? }
def change(w: Writable) -> void {
    let _ = w as Restricted;
}
