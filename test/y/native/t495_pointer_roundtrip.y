// flags: --gc=never
// Converting a numeric address back to a pointer does not allocate.
def read_at(address: long) noalloc -> long {
    let p: *long = ptr_from(address)
    return *p
}
let n = 42
for i in 0..2 { println(read_at(ptr_addr(&n))) }
