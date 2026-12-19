// expect-error: positional argument after named argument
def place(x: long, y = 0) -> long { x + y };
print(place(x: 1, 2));
