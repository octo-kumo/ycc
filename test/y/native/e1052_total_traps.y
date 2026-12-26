// expect-error: 'divide' is total, but may trap or fail to terminate
// expect-error: 'remainder' is total, but may trap or fail to terminate
// expect-error: 'radix' is total, but may trap or fail to terminate
// expect-error: 'read_byte' is total, but may trap or fail to terminate
// expect-error: 'as_int' is total, but may trap or fail to terminate
// expect-error: 'shift_bits' is total, but may trap or fail to terminate
// expect-error: 'host_id' is total, but may trap or fail to terminate
def divide(n: long, d: long) total -> long { n /= d; n }
def remainder(n: long, d: long) total -> long { mod(n, d) }
def radix(n: long) total -> long { n / 0x0 }
def read_byte(s: str, i: long) total -> long { byte_at(s, i) }
def as_int(n: f32) total -> long { n as long }
def shift_bits(n: long, bits: long) total -> long { n << bits }
def host_id() total -> long { gpu_global_id() }
