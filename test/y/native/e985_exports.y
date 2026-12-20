// expect-error: does not export 'internal'
// expect-error: does not export 'Hidden'
import module_api;
print(module_api.internal());
let x: module_api.Hidden = { n: 2 };
