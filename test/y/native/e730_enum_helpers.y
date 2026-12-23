// expect-error: 17:10: error: a case gives its name with a call: write '.name()'
// expect-error: 18:14: error: enum Color has no case 'name' (it has Red, Green)
// expect-error: 19:14: error: enum Color has no case 'Pink' (it has Red, Green)
// expect-error: 20:20: error: cannot call [str] (not a function)
// expect-error: 21:10: error: 'names' belongs to the enum, not to a value of it: write 'Color.names'
// expect-error: 22:10: error: S.A needs its field 'x', so S has no list of its cases
// expect-error: 25:23: error: unsupported JSON conversion type: F
// expect-error: 26:7: error: unsupported JSON conversion type: { t: (long, long) }
// expect-error: 27:23: error: enum Color has no case 'Blue' (it has Red, Green)
// expect-error: 29:10: error: default value of field 'c': Color has no case 'Blue' (it has Red, Green)
// expect-error: 30:10: error: default value of field 'c': Color has no case 'Pink' (it has Red, Green)
// expect-error: 31:33: error: no case of F can be written without fields
import json;
enum Color { Red, Green }
enum S { A { x: long }, B }
let c = Color.Red;
println(c.name);
println(Color.name);
println(Color.Pink);
println(Color.names());
println(c.names);
println(S.cases);
enum F { A { f: long -> long } }
type R = { t: (long, long) };
println(json.stringify(F.A { f: x => x }));
match json.decode<R>(json.nul()) { _ => {} }
def d(c: Color = Color.Blue) {}
def e(c: Color = "Red") {}
enum G { X { c = Color.Blue } }
enum H { X { c: Color = Color.Pink } }
println(Color.names.length, "x" to F, Color.Red to str);
