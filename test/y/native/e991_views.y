// expect-error: readonly
// expect-error: cannot modify through readonly view
type Row = { data: [long] };
def change(xs: [long]) { xs += 2; }
def render(xs: readonly [Row]) {
    let a = xs[0].data;
    let captured = () => { a[0]++; };
    captured();
    change(a);
    xs[0].data += 3;
}
