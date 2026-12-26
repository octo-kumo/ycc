// expect-error: 'through_alias' is pure, but has side effects or mutates arguments
// expect-error: 'through_field' is pure, but has side effects or mutates arguments
// expect-error: 'through_iteration' is pure, but has side effects or mutates arguments
// expect-error: 'through_append' is pure, but has side effects or mutates arguments
// expect-error: 'through_rebinding' is pure, but has side effects or mutates arguments
type Box = { n: long };
def through_alias(b: Box) pure -> void { let a = b; a.n = 1; }
def through_field(b: Box) pure -> void { b.n++; }
def through_iteration(xs: [Box]) pure -> void { for x in xs { x.n += 1; } }
def through_append(xs: [long], ys: [long]) pure -> void { xs += ys[:]; }
def through_rebinding(b: Box) pure -> void {
    let a: Box = { n: 0 };
    for i in 0..2 { a.n++; a = b; }
}
