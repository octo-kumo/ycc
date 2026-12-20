// expect-error: expected MountId, got Fd
// expect-error: expected Fd, got long
distinct type Fd = long;
distinct type MountId = long;
let file = Fd(2);
let id: MountId = file;
let bad: Fd = 2;
