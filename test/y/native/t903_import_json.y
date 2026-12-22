import std.json as J;
import { Val as Value, stringify as text } from std.json;
let v: Value = J.encode<long>(42);
println(text(v));
let obj = json{score: 6};
println(J.as_long(obj.score!)!);
