import stats from "../../src/tools/ytest/benchstats.y";

assert stats.delta(100, 110) == 100000
assert stats.delta(100, 90) == -100000
assert stats.median([9, 1, 7, 3]) == 5
let mixed = stats.summarize([-100, 2, 3, 2, -1, 6]);
assert mixed.change == 2
assert mixed.low == -100
assert mixed.high == 6
assert mixed.verdict == "inconclusive"
let slower = stats.summarize([-100, 1, 2, 3, 4, 5, 6, 7, 8, 100]);
assert slower.low == 1
assert slower.high == 8
assert slower.verdict == "REGRESSION"
assert stats.summarize([-5, -4, -3, -2, -1, -1]).verdict == "WIN"
let tied: [long] = [];
for i in 0..200 { tied += 0 }
assert stats.summarize(tied).verdict == "inconclusive"
assert stats.count(1, 10000000, 200000) == 6
assert stats.count(13, 10000000, 200000) == 14
assert stats.count(1, 1000, 200000) == 32
let src = "/root/bench/y/fmath.y";
let timing = "fsum (asm)    : 1.230 ns/element\n";
assert stats.output(src, timing) == "fsum (asm)    : ns/element\n"
assert stats.output(src, "sink: xyz ns/element") == "sink: xyz ns/element"
assert stats.output("/user/fmath.y", timing) == timing
assert stats.output("/root/bench/y/tmath.y", "exp:  4.26 ns/call\nsink 5") == "exp: ns/call\nsink 5"
