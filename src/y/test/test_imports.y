// The full native import graph is exercised by test_all_imports.y.
// Here exercise a call chain across multiple exports of the same module.
import multi from "./support/multi.y"

test chained_exports {
    assert multi.f(5) == 6
    assert multi.g(5) == 12
    assert multi.h(5) == 11
}
