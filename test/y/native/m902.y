type Box<T> = { value: T };
def wrap<T>(value: T) -> Box<T> { { value: value } };
