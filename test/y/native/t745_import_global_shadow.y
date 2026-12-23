let b = 1;
import p from "./m745/p.y";
let a = 10;

def local_shadow() -> long {
    let a = 99;
    a + p.a
};

println(a);
println(p.a);
println(b);
println(p.b);
println(local_shadow());
