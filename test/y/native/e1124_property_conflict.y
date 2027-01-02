// expect-error: conflicts with an existing field
type Box = { width: long }
def (b: Box) get width() -> long { 1 }
