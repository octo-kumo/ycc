// expect-error: type 'Plain' has no constructor ('def new Plain(...)')
type Plain = { x: long };
let p = new Plain();
