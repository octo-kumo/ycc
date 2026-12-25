// Regression: vbug_002 (record .length field) and vbug_004 (shadowed len/math)
def id<T>(x: T) -> T { x }
let r = { length: "abcd" };
def len(x: long) -> str { "custom" }
let math = { sqrt: (x: long) => "not_float" };
println(f"{id(r.length)} {id(len(1))} {id(math.sqrt(4))}");
