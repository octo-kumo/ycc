// expect-error: recursive value layout
type A = value { b: B }
type B = value { a: A }
