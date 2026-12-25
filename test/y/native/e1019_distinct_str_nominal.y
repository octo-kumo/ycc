// expect-error: cannot mix
// expect-error: compares Tag with [str]
distinct type Name = str;
let n: Name = "a" as Name;
let _a = n + "b";
distinct type Tag = [str];
let t: Tag = ["a"] as Tag;
println(t == ["a"]);
