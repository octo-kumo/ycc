def main(argv: [str]) -> long {
    assert argv == ["ycc", "--emit-c", "/tmp/test.c", "/tmp/test.y"]
    len(argv)
};

let result = main(["ycc", "--emit-c", "/tmp/test.c", "/tmp/test.y"]);
assert result == 4
