// expect-error: missing required argument 'x'
def place(x: long, y = 0) -> long { x + y };
print(place(y: 2));
