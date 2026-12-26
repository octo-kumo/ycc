// The trap is observable even when nobody reads the result.
def rem(n: long, divisor: long) -> long { mod(n, divisor) }
rem(42, 0);
println("unreachable");
