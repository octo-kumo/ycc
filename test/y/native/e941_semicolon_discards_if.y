// expect-error: 'answer' body: expected long, got void
def answer(flag: bool) -> long {
    if (flag) { 42 }
    else { 0 }; // discard the whole conditional
}
print(answer(true));
