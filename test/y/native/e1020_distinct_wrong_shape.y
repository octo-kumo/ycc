// expect-error: cannot convert
// expect-error: cannot convert
type R = { x: long };
type S = { y: str };
distinct type Tag = R;
let s: S = { y: "hi" };
let _t = s as Tag;
distinct type Ints = [long];
let a: [str] = ["hi"];
let _b = a as Ints;
