// expect-error: this MMIO read
type Regs = packed { word: u32 }
def badread(p: MMIO[Regs]) pure -> long { p.word }
