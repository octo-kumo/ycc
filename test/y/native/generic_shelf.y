type Box<T> = { payload: T };
def box<T>(x: T) -> Box<T> { { payload: x } };
def first<T>(xs: [T]) -> Result<Box<T>, str> {
    if (len(xs) == 0) { return { error: "empty" }; };
    { value: box<T>(xs[0]) }
};
