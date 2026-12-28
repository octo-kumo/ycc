// expect-error: view requires a nonempty shape with statically known rank (use [h, w] or [long; N])
let dims: [long] = [2, 3];
let result = range(6).view(dims);
