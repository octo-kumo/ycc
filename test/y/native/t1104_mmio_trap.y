// Even an unused binding validates its dynamic address before any access.
type Regs = packed { word: u32 }
def bind(base: long) -> MMIO[Regs] { mmio(Regs, base) }
bind(1)
println("unreachable")
