let xs = range(6);
let v = try xs.view([2, 3]) catch { _ => { exit(2); } };
xs.pop();
println(v[1][-1]);
