// Strict parser versus the whitespace-tolerant conversion operator.
import math;
print(math.parse_long("0")!);
print(math.parse_long("-7")!);
print(math.parse_long("+42")!);
print(math.parse_long("9223372036854775807")!);
print(math.parse_long("-9223372036854775808")!);
print(math.parse_long("12abc") == none);
print(math.parse_long("") == none);
print(math.parse_long(" 12 ") == none);
print(math.parse_long("0x10") == none);
print(math.parse_long("-") == none);
print(math.parse_long("+") == none);
print(math.parse_long("9223372036854775808") == none);
print(math.parse_long("-9223372036854775809") == none);
print(math.parse_long("999999999999999999999") == none);
print(math.parse_long("1_000") == none);
print("12abc" to long == none, " ", "" to long == none, " ", "0x10" to long == none, " ", (" 12 " to long)!, " ", ("12" to long)!);
