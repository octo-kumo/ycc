// Ordinary memory, exact-width volatile access, fixed buffers, explicit
// endian conversion and Result propagation all run without host calls.
import kernel
import std.struct
import virtio from "../../os/kernel/virtio.y"

type Regs = packed { status: u16be, _: u16, flags: u32, data: long }
type Error = { word: long }
def check_port(base: long) -> Result<void, Error> {
    let r = mmio(Regs, base)
    r.flags = 3
    if r.flags != 3 { fail {word: 1} }
    r.status = 0xabcd
    r.data = 42
    if r.status != 0xabcd { fail {word: 2} }
}
def probe(base: long) {
    try check_port(base)
    let p: *Regs = ptr_from(base)
    if p.data != 42 { fail {word: 3} }
    p.flags as long
}

kernel.init()
let buf: [long; 2] = [0; 2]
let result = try probe(ptr_addr(buf.ptr)) catch e => -e.word
println(result, " ", buf[0] & 65535, " ", buf[1])
let raw = struct.u32be(0x12345678)
println(struct.get_u16be(raw, 1), " ", struct.get_u16le(raw, 1))
println(sizeof(virtio.CommonCfg), " ", offsetof(virtio.CommonCfg, status),
    " ", offsetof(virtio.CommonCfg, queue_select), " ", offsetof(virtio.CommonCfg, notify_off),
    " ", offsetof(virtio.CommonCfg, desc_lo), " ", offsetof(virtio.CommonCfg, driver_lo),
    " ", offsetof(virtio.CommonCfg, device_lo))
kernel.kexit(9)
