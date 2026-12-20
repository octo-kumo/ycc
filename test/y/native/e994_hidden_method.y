// expect-error: does not export 'hidden'
// expect-error: does not export 'CODE'
import module_access;
let disk: module_access.Disk = { number: 2 };
print(disk.public());
print(disk.hidden());
print(module_access.CODE);
