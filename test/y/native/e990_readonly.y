// expect-error: readonly
type Disk = { id: long };
type Mount = { path: str };
type Item = Disk | Mount;
def write(disk: Disk) { disk.id = 9; }
def render(xs: readonly [Item]) {
    for x in xs {
        match x {
            Disk d => { let a = d; write(a); a.id = 8; },
            Mount m => { m.path = ""; }
        };
    };
}
