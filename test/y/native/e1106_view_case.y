// expect-error: cannot retain a borrowed view Result case; keep the Result or extract .value or .error
type Row = View[long; 1]
def raw_ok(xs: [long]) -> Ok<Row> {
    xs.view([-1]) as Ok<Row>
}
def raw_error(xs: [long]) -> Err<ShapeError> {
    let r = xs.view([1])
    r as Err<ShapeError>
}
def closure(xs: [long]) -> () -> long {
    let ok = xs.view([-1]) as Ok<Row>;
    () => ok.value[0]
}
