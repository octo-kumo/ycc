// A builtin's name defined by the program, or privately by an imported file,
// is that file's own. Every other file still means the builtin.
import lib from "./m704/flat.y";
import { fit, least } from "./m704/named.y";
import std.sort;

def clamp(s: str) -> str { s + "!" }
def min(a: str) -> str { a + "?" }
def len(a: long, b: long) -> long { a * b }
let max = 7;

println(clamp("x"), min("y"), len(3, 4), max)
println(fit(20), " ", least([4, 2, 9]))
// flat.y defines abs for itself and exports only twice.
println(lib.twice(4), " ", abs(-3))
// Instances of the std templates mean the builtins too.
println(sort.asc<long>([3, 1, 2]), sort.by([3, 1, 2], (a, b) => a > b))
{
    // A local definition still wins.
    let len = 5;
    println(len)
}
