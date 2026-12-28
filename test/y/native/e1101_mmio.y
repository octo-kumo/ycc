// expect-error: MMIO base requires 4-byte alignment
// expect-error: misaligned MMIO register 'b' at offset 1
// expect-error: MMIO requires a packed register block
// expect-error: MMIO register 'p' must be an 8, 16, 32 or 64-bit integer
// expect-error: let 'q': expected packed
// expect-error: let 'p': expected *packed
// expect-error: MMIO does not support implicit read-modify-write; read and write explicitly
// expect-error: MMIO base is null or the address range wraps
// expect-error: MMIO: field 'v' of type [long] cannot live in a packed record
// expect-error: MMIO register 'v' must be an 8, 16, 32 or 64-bit integer
// expect-error: MMIO base must be an integer address
// expect-error: mmio requires a packed type and a mapped address: mmio(Regs, base)
type Regs = packed { word: u32 }
type Bad = packed { a: byte, b: u32 }
type Flags = bits u8 { ready, _: 7 }
type Ptr = packed { p: *byte }
let r = mmio(Regs, 0x1000)
let a = mmio(Regs, 3)
let b = mmio(Bad, 0x1000)
let c = mmio(Flags, 0x1000)
let d = mmio(Ptr, 0x1000)
let q: Regs = r
let p: *Regs = r
r.word += 1
r.word++
let z = mmio(Regs, 0)
let wrap = mmio(Regs, -1)
type Bad2 = packed { v: [long] }
type Bad3 = packed { v: [byte; 8] }
let managed = mmio(Bad2, 0x1000)
let block = mmio(Bad3, 0x1000)
let text = mmio(Regs, "port")
let too = mmio(Regs)
