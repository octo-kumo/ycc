import cond from "./support/cond.y";
assert cond.classify(-1) == "neg"
assert cond.classify(0) == "zero"
assert cond.classify(5) == "pos"
