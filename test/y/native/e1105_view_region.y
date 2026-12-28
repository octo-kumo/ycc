// expect-error: 8:9: error: a reference made in this region is returned out of it
// expect-error: 16:9: error: a reference made in this region is returned out of it
// expect-error: 24:3: error: a reference made in this region escapes to 'r', which outlives it
type Row = View[long; 1]
def escape(i: long) -> Result<Row, ShapeError> {
    region {
        let xs = [i, i];
        return xs.view([2]);
    }
    [i].view([1])
}
def escape_row(i: long) -> Row {
    region {
        let xs = [i, i];
        let rows = try xs.view([2,1]) catch _ => { exit(1) }
        return rows[0];
    }
    try [i].view([1]) catch _ => {exit(2)}
}
let xs = range(6)
let r = try xs.view([6]) catch _ => {exit(1)}
region {
  let local = [1,2,3]
  r = try local.view([3]) catch _ => {exit(1)}
}
