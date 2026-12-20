// expect-error: ambiguous type argument
def pair<T>(a: T, b: T) -> [T] { [a, b] }
print(pair(1, "two"));
