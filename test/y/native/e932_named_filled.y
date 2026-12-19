// expect-error: argument 'x' already supplied by position
def place(x: long, y = 0) -> long { x + y };
print(place(1, x: 2));
