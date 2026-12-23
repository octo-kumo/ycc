// expect-error: cannot modify 'm': it is a constant
// expect-error: cannot modify 'm': it is a constant
// expect-error: cannot modify 's': it is a constant
// expect-error: cannot modify 's': it is a constant
const m: {str => long} = {"a": 1};
m.put("b", 2);
m.remove("a");
const s: {long} = set{1, 2};
s.add(3);
s.remove(1);
