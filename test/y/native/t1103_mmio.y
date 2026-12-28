// A binding does not touch, clear, or copy the register block.
type Regs = packed { byte0: u8, status: i8, count: u16be, flags: u32, addr: i64 }
def bind(base: long) noalloc -> MMIO[Regs] { mmio(Regs, base) }
def sample(regs: MMIO[Regs]) noalloc -> long {
    regs.flags = 42
    regs.flags = 42
    let a = regs.flags
    let b = regs.flags
    a + b
}
let fixed = mmio(Regs, 0x1000)
let buf: [long; 2] = [-1; 2]
let base = ptr_addr(buf.ptr)
let ordinary: *Regs = ptr_from(base)
let regs = bind(base)
println(regs.byte0, " ", regs.status, " ", regs.count)
regs.byte0 = 129
regs.status = -4
regs.count = 0x1234
regs.addr = 0x1234567890
println(sample(regs))
println(ordinary.byte0, " ", ordinary.status, " ", ordinary.count, " ", ordinary.addr)
println((buf[0] >> 16) & 65535)
ordinary.flags = 90
println(regs.flags, " ", sizeof(Regs), " ", offsetof(Regs, flags), " ", offsetof(Regs, addr))
