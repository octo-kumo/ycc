// expect-error: getter and setter types differ for 'size'
type Box = { width: long }
def (b: Box) set size(w: long) -> void { b.width = w }
def (b: Box) get size() -> float { b.width as float }
