// a captured variable on the RIGHT of a comparison in a condition
def lit_left(v: long) -> bool { let g = () => { if (4 == v) { true } else { false } }; g() };
def lt(v: long) -> bool { let g = () => { if (3 < v) { true } else { false } }; g() };
def ne(v: long) -> bool { let g = () => { if (4 != v) { true } else { false } }; g() };
def both(x: long, v: long) -> bool { let g = () => { if (x == v) { true } else { false } }; g() };
println(lit_left(4)); println(lit_left(5));
println(lt(4)); println(lt(3));
println(ne(4)); println(ne(5));
println(both(7, 7)); println(both(7, 8));
let xs = [1, 2, 3];
let hits = 0;
let want = 2;
xs.foreach((x) => { if (x == want) { hits += 1; } });
println(hits);
