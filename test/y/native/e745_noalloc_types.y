// expect-error: 5:13: error: 'need_noalloc' arg 0: expected (long) noalloc -> long, got (long) -> long
// expect-error: 6:34: error: write 'noalloc' before '->'
def need_noalloc(f: (long) noalloc -> long) noalloc -> long { f(1) }
let g: (long) -> long = (x: long) => x + 1;
need_noalloc(g);
def wrong_order(x: long) -> long noalloc { x }
