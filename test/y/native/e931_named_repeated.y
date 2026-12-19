// expect-error: repeated named argument 'x'
def place(x: long, y = 0) -> long { x + y };
print(place(x: 1, x: 2));
