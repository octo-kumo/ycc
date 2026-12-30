// Independent C ABI oracle. The compiler never invokes a C toolchain.
#include "ffi_test.h"
#include <assert.h>
#include <pthread.h>
#include <stdio.h>

static void *exercise(void *arg) {
    (void)arg;
    for (int i = 0; i < 256; i++) {
        next_value();
        assert(arithmetic(-3, 45) == 42);
        assert(widths(-100, -30000, INT32_C(-2147483647), 61000, UINT32_C(3234567890),
                      202, -1, INT64_C(5049833212345)) == INT64_C(5050920327689));
        assert(mix(1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11) == 66);
        assert(!flip(true) && flip(false) && half(7.0f) == 3.5f);

        Pair p = pair((Pair){-7, 0.75});
        assert(p.first == -6 && p.second == 43);
        Wide w = wide((Wide){-30231, 4.5, INT64_C(9211031348234)}, 1);
        assert(w.a == -30231 && w.b == 4.5 && w.c == INT64_C(9211031348235));
        Point s = point((Point){1.25f, 2.5f, 3.75f});
        assert(s.x == 1.25f && s.y == 2.5f && s.z == 3.75f);
        Parcel box = parcel((Parcel){7, {1, 2, 3}, {-100, 110, 421}, UINT64_C(4250800000)});
        assert(box.tag == 7 && box.p.y == 3 && box.data[2] == -93 && box.size == UINT64_C(4250800001));

        uint8_t bytes[8] = {0};
        set_bytes(bytes, 7);
        assert(bytes[6] == 7 && bytes[7] == 0);
        int64_t h = create_item(123);
        assert(item_length(h) == 8 && drop_item(h));
        assert(item_length(h) == -1 && !drop_item(h));
    }
    return NULL;
}

int main(void) {
    pthread_t threads[4];
    for (int i = 0; i < 4; i++) assert(!pthread_create(&threads[i], NULL, exercise, NULL));
    for (int i = 0; i < 4; i++) assert(!pthread_join(threads[i], NULL));
    assert(next_value() == 40 + 4 * 256 + 1);
    puts("C host passed");
}
