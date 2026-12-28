// expect-error: void record field 'field' has no representation
// expect-error: void record field 'error' has no representation
type Impossible = {field: void}
type Invalid = Result<long, void>
