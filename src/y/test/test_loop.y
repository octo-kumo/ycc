import loop from "./support/loop.y";
assert loop.count(-1) == 0
assert loop.count(0) == 0
assert loop.count(5) == 5
