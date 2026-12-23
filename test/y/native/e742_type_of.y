// expect-error: 6:5: error: type(...) takes a type, e.g. type(Config); use typeof(x) for a value
// expect-error: 7:13: error: unknown type 'Nope'
// expect-error: 8:17: error: record has no field 'names'
// expect-error: 9:11: error: cannot call { name: str, kind: str, of: [Type], fields: [Field], cases: [Case] } (not a function)
enum Op { A, B };
type(3);
let t = type(Nope);
println(type(Op).names);
type(long)(3);
