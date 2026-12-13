/** Return a stably sorted copy. `less(a,b)` means a comes strictly before b.
Bottom-up merge sort uses O(n) space and O(n log n) comparisons. */
def by<T>(xs: [T], less: (T, T) -> bool) -> [T] {
    let n = len(xs);
    let dst = xs[:];
    if (n < 2) { return dst; };
    let src = xs;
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
                if (right == hi || (left < mid && !less(src[right], src[left]))) {
                    dst[i] = src[left];
                    left++;
                } else {
                    dst[i] = src[right];
                    right++;
                };
            };
            lo = hi;
        };
        width *= 2;
        if (width >= n) { return dst; };
        let swap = src;
        src = dst;
        // Never write into the caller's array, even on the second pass.
        dst = if (width == 2) { xs[:] } else { swap };
    };
    dst
};

/** Stable ascending order for elements supporting `<`. */
def asc<T>(xs: [T]) -> [T] {
    by<T>(xs, def (a: T, b: T) -> bool { a < b })
};

/** Stable descending order for elements supporting `<`. */
def desc<T>(xs: [T]) -> [T] {
    by<T>(xs, def (a: T, b: T) -> bool { b < a })
};
