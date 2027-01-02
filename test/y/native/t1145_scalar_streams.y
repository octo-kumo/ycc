// A synchronous literal append must stage all the values, in order, before
// growing the destination. A drained stream keeps its aliases and capacity.
def drain(a: [f32]) -> void { while a.length { a.pop() } }
def take(a: [f32]) -> f32 { a.pop()! }
let a: [f32] = [1f, 2f, 3f, 4f]
let alias = a
a += [take(alias), take(a), 5f, a[1]]
assert alias == [1f, 2f, 4f, 3f, 5f, 2f]
assert a.shift()! == 1f
drain(a)
drain(alias)
assert !a.length
for i in 0..512 { a += [3f, 4f, i as f32, 6f] }
assert alias.length == 2048 && alias[2046] == 511f
let bytes = b"abcdef"
bytes.shift()
bytes.pop()
bytes += ['z']
assert from_bytes(bytes) == "bcdez"
while len(bytes) { bytes.pop(); }
assert !bytes.length
let count = 0
while a.length { a.pop(); count++ }
assert count == 2048
let ids = [9, 10, 11]
while ids.length { ids.pop() }
assert ids.length == 0
// The first call grows, the second exactly fills the remaining capacity.
def row(xs: [f32], a: f32, b: f32, c: f32, d: f32) -> void { xs += [a, b, c, d] }
let rows: [f32] = []
row(rows, 1f, 2f, 3f, 4f)
row(rows, -5f, 6f, 7f, 8f)
assert rows == [1f, 2f, 3f, 4f, -5f, 6f, 7f, 8f]
rows.shift()
rows.pop()
rows.pop()
rows.pop()
rows.pop()
row(rows, 9f, 10f, 11f, 12f)
assert rows == [2f, 3f, 4f, 9f, 10f, 11f, 12f]

// Mutating the destination while evaluating the RHS can change both its
// backing store and whether the outer append needs to grow.
def grow(xs: [long], i: long) -> long {
    xs += [i, i + 1, i + 2]
    xs.length
}
let xs: [long] = []
xs += [1, 2, 3, 4]
xs += [xs.length, grow(xs, 5), 99, xs[6]]
assert xs == [1, 2, 3, 4, 5, 6, 7, 4, 7, 99, 7]
xs += [xs[0], grow(xs, 8), 100, xs[13]]
assert xs == [1, 2, 3, 4, 5, 6, 7, 4, 7, 99, 7, 8, 9, 10, 1, 14, 100, 10]
let moved = [1, 2, 3, 4, 5, 6]
let old = moved
moved += [moved.length, grow(old, 7), old[8], moved.length]
assert old == [1, 2, 3, 4, 5, 6, 7, 8, 9, 6, 9, 9, 9]

def pairs(data: [byte], x: byte, y: byte) -> void { data += [x, y] }
let text = b"abcdef"
text.pop()
text.pop()
pairs(text, 'x', 'y')
assert from_bytes(text) == "abcdxy"
def words(data: [i16], x: i16, y: i16) -> void { data += [x, y, y, x] }
let signed: [i16] = []
words(signed, 1, 2)
words(signed, -32768, 32767)
assert signed[4] == -32768 && signed[5] == 32767 && signed[6] == 32767 && signed[7] == -32768
println("scalar streams ok")
