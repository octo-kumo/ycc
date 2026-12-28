// expect-error: cannot replace a view row; assign an element instead
let v = try range(6).view([2, 3]) catch { _ => { exit(1); } };
v[0] = v[1];
