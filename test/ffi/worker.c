// Call back into the *waiting* program on unrelated native threads.
// No Y runtime is linked into this library.
#include <pthread.h>
#include <stdint.h>
#include <assert.h>
#include <stdio.h>

typedef int64_t (*Callback)(int64_t);
typedef struct { Callback call; int64_t sum; } Job;

int64_t plus(int64_t a, int64_t b) { return a + b; }
int64_t once(Callback call, int64_t n) { return call(n); }
void buffered(void) { puts("C stream"); }
int64_t sum_words(int64_t a, int64_t b, int64_t c, int64_t d, int64_t e,
                  int64_t f, int64_t g, int64_t h, int64_t i) {
    return a + b + c + d + e + f + g + h + i;
}

typedef struct { int8_t tag; double value; } Mixed;
typedef struct { double a, b, c, d; } Quad;
typedef struct { int64_t low, high; } Words;
typedef Quad (*Transform)(Mixed, Quad);

// AMD64 has only one integer register left at 'pair'. Both its words
// must spill, and 'm' must still get that last register plus an XMM lane.
int64_t spill(int64_t a, int64_t b, int64_t c, int64_t d, int64_t e,
              Words pair, Mixed m, int64_t tail) {
    assert(a == 1 && b == 2 && c == 3 && d == 4 && e == 5);
    assert(pair.low == 6 && pair.high == 7 && m.tag == -4 && m.value == 12.5);
    return tail;
}

// Mixed bank aggregate in SysV, indirect copies on Windows and a 4-lane
// homogeneous floating aggregate in AAPCS64.
Quad transform(Transform call, Mixed m, Quad q) {
    assert(m.tag == -4 && m.value == 12.5);
    assert(q.a == 1 && q.b == 2 && q.c == 3 && q.d == 4);
    Quad out = call(m, q);
    assert(out.a == -4 && out.b == 12.5 && out.c == 3 && out.d == 4);
    out.d = 10;
    return out;
}

static void *run(void *arg) {
    Job *job = arg;
    for (int i = 0; i < 32; i++) job->sum += job->call(35);
    return NULL;
}

int64_t invoke(Callback call) {
    Job jobs[4];
    pthread_t threads[4];
    int64_t sum = 0;
    for (int i = 0; i < 4; i++) {
        jobs[i] = (Job){call, 0};
        assert(!pthread_create(&threads[i], NULL, run, &jobs[i]));
    }
    for (int i = 0; i < 4; i++) {
        assert(!pthread_join(threads[i], NULL));
        sum += jobs[i].sum;
    }
    return sum;
}
