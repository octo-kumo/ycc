// Same pixels, boundary convention, and matrix as workloads.y. Run with
// "large" to exceed the cache. Compare equivalent checked flat and view sums.
import std.par
type Grid = View[long; 2]
def grid(xs: [long], n: long) noalloc -> Grid {
    try xs.view([n, n]) catch _ => { exit(1) }
}

def stencil(p: par.Pool, src: [long], n: long) -> [long] {
    let out = src[:]
    let a = grid(src, n)
    let b = grid(out, n)
    p.for_2d(n, n, (x, y) => {
        b[y][x] = a.clamped(y - 1, x) + a.clamped(y + 1, x)
            + a.clamped(y, x - 1) + a.clamped(y, x + 1)
    })
    out
}

def square(p: par.Pool, src: [long], n: long) -> [long] {
    let out = src[:]
    let a = grid(src, n)
    let b = grid(out, n)
    p.for_2d(n, n, (x, y) => {
        let sum = 0
        for k in 0..n { sum += a[y][k] * a[k][x] }
        b[y][x] = sum
    })
    out
}

def flat_sum(xs: [long], n: long) noalloc -> long {
    let s = 0
    for y in 0..n { for x in 0..n { s += xs[y * n + x] } }
    s
}

def view_sum(a: Grid, n: long) noalloc -> long {
    let s = 0
    for y in 0..n { for x in 0..n { s += a[y][x] } }
    s
}

def measure(p: par.Pool, size: long) -> void {
    let n = size > 65539 ? 2049 : min(size, 513)
    let pixels = range(n * n)
    let side = min(size, 93)
    let matrix = range(side * side).fill(i => i % 11)
    let start = clock_us()
    let filtered = stencil(p, pixels, n)
    let mid = clock_us()
    let product = square(p, matrix, side)
    let end = clock_us()
    for y in 0..n {
        for x in 0..n {
            let want = pixels[max(0, y - 1) * n + x] + pixels[min(n - 1, y + 1) * n + x]
                + pixels[y * n + max(0, x - 1)] + pixels[y * n + min(n - 1, x + 1)]
            if filtered[y * n + x] != want { exit(2) }
        }
    }
    for y in 0..side {
        for x in 0..side {
            let want = 0
            for k in 0..side { want += matrix[y * side + k] * matrix[k * side + x] }
            if product[y * side + x] != want { exit(3) }
        }
    }
    let first = grid(pixels, n)
    let last = first
    for i in 0..5000 { last = try last.view([n, n]) catch _ => { exit(4) } }
    let a = clock_us()
    let flat = flat_sum(pixels, n)
    let b = clock_us()
    let one = view_sum(first, n)
    let c = clock_us()
    let many = view_sum(last, n)
    let d = clock_us()
    if flat != one || one != many { exit(5) }
    println(p.n, " ", n, " ", mid - start, " ", end - mid, " ", b - a, " ", c - b, " ", d - c)
}

println("workers width stencil_us square_us flat_us one_us many_us")
for workers in [1, 4] {
    let p = par.pool(workers)
    for n in [0, 1, 13, 65539] { measure(p, n) }
    if len(argv()) > 1 { measure(p, 4194307) }
    p.close()
}
