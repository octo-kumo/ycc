// expect-error: 11:18: error: 'mix' is noalloc, but calls 'label', which allocates
// expect-error: 16:8: error: 'bad_append' is noalloc, but allocates (this array append)
// expect-error: 21:5: error: 'bad_region' is noalloc, but allocates (this region block)
// expect-error: 29:6: error: 'bad_indirect' is noalloc, but calls through 'f', whose type is not noalloc
// expect-error: 33:5: error: 'bad_literal' is noalloc, but allocates (this allocation)
// expect-error: 40:14: error: 'make_len' allocates, so it does not satisfy noalloc
// expect-error: 41:19: error: this function is noalloc, but allocates (this allocation)
def label(n: long) -> str { f"item {n}" }

def mix(buf: [float]) noalloc -> void {
    let s = label(buf.length);
    println(s);
}

def bad_append(xs: [long]) noalloc -> void {
    xs += 1;
}

def bad_region() noalloc -> long {
    let out = 0;
    region {
        let a = [1, 2];
        out = a[0];
    }
    out
}

def bad_indirect(f: (long) -> long, x: long) noalloc -> long {
    f(x)
}

def bad_literal() noalloc -> [long] {
    [1, 2, 3]
}

def need_noalloc(f: (long) noalloc -> long) noalloc -> long { f(1) }

def make_len(x: long) -> long { let a = [x]; a.length }

need_noalloc(make_len);
need_noalloc(x => [x][0]);
