// Keep this as the only math call: another kernel can pull in math.s
// and hide a missing runtime dependency for y_scale.
import std.math;
let values = [1.0, 2.5]
math.fscale(values, 100.0)
println(values)
