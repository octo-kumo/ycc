// expect-error: setter needs one argument and -> void
type Box = { width: long }
def (b: Box) set size(w: long) -> long { b.width = w; w }
