// expect-error: 'fs.write' arg 1: expected [byte], got [long]
// A [long] is no [byte]: the layouts differ, so nothing converts it.
import fs;
let data: [long] = [65];
fs.write("ycc-not-written", data, -1);
