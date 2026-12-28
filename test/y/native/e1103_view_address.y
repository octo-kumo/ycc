// expect-error: cannot take the address of an inline view
let xs = range(2)
let v = try xs.view([2]) catch _ => {exit(1)}
let a = [v]
let b = [xs.view([1])]
let p = a.ptr
let q = &b[0]
let t = &v
