// expect-error: is compute, but is not GPU-compute compatible
def greet(s: str) compute -> str { s }
println(greet("hi"));
