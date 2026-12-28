// expect-error: cannot discard readonly access
type Row = View[long; 1]
const xs = [2, 3]
let result = xs.view([2]);
(result as Ok<Row>).value[0] = 4
