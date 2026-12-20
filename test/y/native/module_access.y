type Disk = { number: long };
const CODE = 42;
def (d: Disk) hidden() -> long { d.number }
def (d: Disk) public() -> long { d.hidden() }
def internal<T>(n: T) -> T { n }
export { Disk, public };
