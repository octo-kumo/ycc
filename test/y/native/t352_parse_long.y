// Strict parser versus the whitespace-tolerant conversion operator.
import math;
println(math.parse_long("0")!);
println(math.parse_long("-7")!);
println(math.parse_long("+42")!);
println(math.parse_long("9223372036854775807")!);
println(math.parse_long("-9223372036854775808")!);
println(math.parse_long("12abc") == none);
println(math.parse_long("") == none);
println(math.parse_long(" 12 ") == none);
println(math.parse_long("0x10") == none);
println(math.parse_long("-") == none);
println(math.parse_long("+") == none);
println(math.parse_long("9223372036854775808") == none);
println(math.parse_long("-9223372036854775809") == none);
println(math.parse_long("999999999999999999999") == none);
println(math.parse_long("1_000") == none);
println("12abc" to long == none, " ", "" to long == none, " ", "0x10" to long == none, " ", (" 12 " to long)!, " ", ("12" to long)!);
