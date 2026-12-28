// Native allocation event probes. See allocations.gdb. One matched pair per
// case. Both sides own the same inputs before begin_count is called.
type V = View[long; 2]
type R = Result<V, ShapeError>
type Flat = { data: [long] }
type Grid = { data: R }

let phase = 0
def begin_count(i: long) -> void { phase = i }
def end_count() -> void { phase = 0 }

def make(xs: [long], width: long) noalloc -> R { xs.view([-1, width]) }
def generic<T>(xs: [T], n: long) noalloc -> Result<View[T; 2], ShapeError> {
    xs.view([-1, n])
}

def read(r: R) noalloc -> long {
    let v = try r catch e => { return -e.code }
    v[1][3]
}

def capture_flat(xs: [long]) -> () -> long { () => xs[7] }
def capture_grid(xs: [long], n: long) -> () -> long {
    let r = make(xs, n);
    () => read(r)
}

def flat_box(xs: [long]) -> Flat { { data: xs } }
def grid_box(xs: [long]) -> Grid { { data: make(xs, 4) } }
def flat_array(xs: [long]) -> [[long]] { [xs, xs] }
def grid_array(xs: [long]) -> [R] { [make(xs, 4), make(xs, 3)] }

def chain(xs: [long], n: long) noalloc -> long {
    let r = make(xs, 4)
    for i in 0..n {
        let v = try r catch e => { return -e.code }
        r = v.view([2, -1])
    }
    read(r)
}

let xs = range(8)
begin_count(1)
let x = xs[7]
end_count()
begin_count(2)
let a = make(xs, 4)
end_count()
begin_count(3)
let b = make(xs, 3)
end_count()
begin_count(4)
let c = generic(xs, 4)
end_count()
begin_count(5)
let d = chain(xs, 5000)
end_count()
if x != 7 || read(a) != x || read(b) != -4 || read(c) != x || d != x { exit(1) }

begin_count(6)
let f = capture_flat(xs)
end_count()
begin_count(7)
let g = capture_grid(xs, 4)
end_count()
begin_count(8)
let h = capture_grid(xs, 3)
end_count()
if f() != x || g() != x || h() != -4 { exit(2) }

begin_count(9)
let u = flat_box(xs)
end_count()
begin_count(10)
let v = grid_box(xs)
end_count()
if u.data[7] != x || read(v.data) != x { exit(3) }

begin_count(11)
let m = flat_array(xs)
end_count()
begin_count(12)
let n = grid_array(xs)
end_count()
if m[0][7] != x || read(n[0]) != x || read(n[1]) != -4 { exit(4) }
if phase != 0 { exit(5) }
println("values match")
