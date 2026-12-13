// A concrete entry point for seed-built tools and std modules.
// For user-defined arrays see asc<T>, desc<T> and by<T>.
export { sort_str };

/** Return a sorted copy of a string array, ordered by bytes. */
def sort_str(xs: [str]) -> [str] {
    let src = xs[:];
    let n = len(src);
    if (n < 2) { return src; };
    let dst = xs[:];
    let width = 1;
    while (width < n) {
        let lo = 0;
        while (lo < n) {
            let mid = lo + width;
            if (mid > n) { mid = n; };
            let hi = mid + width;
            if (hi > n) { hi = n; };
            let left = lo;
            let right = mid;
            for i in lo..hi {
                if (right == hi || (left < mid && !(src[right] < src[left]))) {
                    dst[i] = src[left];
                    left++;
                } else {
                    dst[i] = src[right];
                    right++;
                };
            };
            lo = hi;
        };
        let swap = src;
        src = dst;
        dst = swap;
        width *= 2;
    };
    src
};
