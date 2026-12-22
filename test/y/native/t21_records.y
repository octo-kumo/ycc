let m = { x: 1, y: "hi", z: true };
println(m.x);
println(m.y);
println(m.z);
println(m.x + 41);

def mkpair() -> { a: long, b: str } {
    { a: 7, b: "seven" }
}
println(mkpair().a);
println(mkpair().b);
