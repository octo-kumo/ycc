// expect-error: a constructor must name a declared type
// expect-error: a constructor returns its type implicitly; remove '-> ...'
type Box = { x: long };
def new long() { 0 }
def new Box(x: long) -> Box { { x: x } }
