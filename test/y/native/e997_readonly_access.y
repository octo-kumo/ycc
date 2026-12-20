// expect-error: cannot discard readonly access
// expect-error: cannot take an element address through readonly view
// expect-error: cannot expose a writable pointer through readonly view
// expect-error: method requires mutable access through readonly view
type Row = { value: long };
def (row: Row) clear() { row.value = 0; }
def inspect(xs: readonly [Row]) {
    let mutable = xs as [Row];
    let addr = &xs[0];
    let raw = xs.ptr;
    xs[0].clear();
}
