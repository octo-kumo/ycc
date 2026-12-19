// expect-error: a reference made in this region is returned out of it
def maximum(x: bigint, y: long) -> bigint {
    region { return max(x, y); }
    0n
};
print(maximum(1n, 42));
