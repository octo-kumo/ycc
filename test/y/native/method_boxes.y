type Box = { value: long };
def make(n: long) -> Box { { value: n } };
def (b: Box) read() -> long { b.value };
export { Box, make, read };
