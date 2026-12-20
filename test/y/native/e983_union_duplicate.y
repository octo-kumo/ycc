// expect-error: equivalent union members
type Disk = { id: long };
type Mount = { id: long };
type Item = Disk | Mount;
