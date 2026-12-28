// expect-error: cannot modify through readonly view
const xs = [1, 2, 3, 4];
let v = try xs.view([2, 2]) catch { _ => { exit(1); } };
v[0][0] = 99;
