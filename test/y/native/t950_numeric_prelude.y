// No math import. Small integers follow arithmetic promotion, not storage width.
let small: i8 = -128;
let limit: u32 = 4294967295;
println(typeof(abs(small)), " ", abs(small), " ", min(small, limit), " ", max(limit, small));
println(clamp(-4, 1, 9), " ", clamp(4, 1, 9), " ", clamp(14, 1, 9), " ", clamp(5, 9, 1));
let top = -1 as u64;
println(typeof(min(0, top)), " ", min(top, limit), " ", max(0, top), " ", abs(top));
println(clamp(top, 0, limit), " ", clamp(limit, 0, top));

const exact = 9007199254740992 + 2;
println(max(1.0, exact) == 9007199254740994.0, " ", typeof(clamp(limit, 0, 1.5)));
println(min(-0.5, small), " ", max(limit, -1.0), " ", clamp(limit, 0, 1.5), " ", abs(-3.5));
let huge = -18446744073709551616n;
println(abs(huge), " ", huge, " ", typeof(min(top, huge)));
println(min(huge, top), " ", max(huge, top), " ", clamp(-2, huge, top));
println(clamp(-3, 0, 7n), " ", clamp(10, -4n, 9));

let order = 0;
def mark(x: long) -> long {
    order = order * 10 + x;
    x
};
let selected = clamp(mark(1), mark(2), mark(3));
println(selected, " ", order);
