// expect-error: a reference made in this region is returned out of it
def bad() -> *byte {
    region {
        let a: [byte; 3] = [0; 3];
        return a.ptr + 1;
    };
    ptr_from(0)
};
