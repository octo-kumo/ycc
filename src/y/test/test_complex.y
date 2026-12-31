import complex from "./support/complex.y";
test record_array {
    let tokens = [{ t: "id", v: "x" }, { t: "num", v: "42" }]
    assert complex.get(tokens, 0) == "id"
    assert complex.get(tokens, 1) == "num"
}
test record_result {
    let pair = complex.make("answer", 42)
    assert pair.x == "answer"
    assert pair.y == 42
}
