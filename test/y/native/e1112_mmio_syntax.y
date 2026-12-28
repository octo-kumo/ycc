// expect-error: expected ')' after the MMIO base, got ','
type Port = packed { a: u32 }
let port = mmio(Port, 4096, 1)
