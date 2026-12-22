import std.sort as S;
import { asc as ascending } from std.sort;
import { Box as Parcel, wrap } from "./m902.y";
let p: Parcel<long> = wrap<long>(8);
let values = [p.value, 5, 9];
println(ascending<long>(values)[0]);
println(S.desc<long>(values)[0]);
