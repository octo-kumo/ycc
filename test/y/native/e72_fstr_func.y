// expect-error: 3:9: error: cannot convert (long) -> long as str
def g(x: long) -> long { x };
print(f"{g}");
// expect-error: 5:9: error: an f-string field takes long/bool/float/bigint/str/array/record/map/option, got (long) -> long
print(f"{g:s}");
