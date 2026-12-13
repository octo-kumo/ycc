// expect-error: a reference made in this region is returned out of it
def failing() -> Result<long, str> { { error: "fail" } }
def f() -> Result<long, str> {
    region { try failing(); }
    { value: 0 }
}
print(f());
