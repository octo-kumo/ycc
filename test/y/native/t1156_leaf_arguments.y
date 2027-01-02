// Integer and SSE argument loads, including a first word beyond disp8.
// Exercise callee cleanup while the caller has other live stack words.
def delta(a: long, b: long) -> long { a - b }
def wedge(x: float, y: float, a: float, b: float) -> float { x * b - y * a }
def wide(a: long, b: long, c: long, d: long, e: long, f: long, g: long, h: long,
    i: long, j: long, k: long, l: long, m: long, n: long, o: long, p: long) -> long {
    a - b - c - d - e - f - g - h - i - j - k - l - m - n - o - p
}

// Noncommutative two-word leaf. Keep operand order and signed zero even
// when both argument expressions and the leaf stay in registers.
def terms(x: float, y: float) -> float { x + x - y * y }
def combine(a: float, b: float, c: float, d: float) -> float { terms(a - b, c - d) }
def number(word: long) -> float {
    let words: [long; 1] = [word]
    let p: *float = ptr_from(ptr_addr(&words[0]));
    *p
}
def bits(x: float) -> long {
    let xs: [float; 1] = [x]
    let p: *long = ptr_from(ptr_addr(&xs[0]));
    *p
}
assert combine(11, 3, 7, 4) == 7
assert bits(combine(number(0x8000000000000000), 0, 0, 0)) == 0x8000000000000000
let q = number(0x7ff8000000001234)
let s = number(0x7ff0000000005678)
assert bits(combine(q, 1, s, 1)) == 0x7ff8000000001234
assert bits(combine(s, 1, q, 1)) == 0x7ff8000000005678

def keep(s: str) -> str { s }
def join_words(s: str, n: long, t: str) -> str { s + n as str + t }
assert wide(1000, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15) == 880
for i in 0..64 {
    assert wedge(2.5, 4, 3, -2) == -17
    let n = delta(4294967296 + i, delta(i, 3))
    assert join_words(keep("arg" + i as str), n, keep("!" + i as str)) == "arg" + i as str + "4294967299!" + i as str
}
println("ok")
