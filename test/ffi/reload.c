#include <assert.h>
#include <dlfcn.h>
#include <stdint.h>
#include <pthread.h>
#include <stdio.h>

static int64_t (*first)(void);

static void *run(void *unused) {
    (void)unused;
    assert(first() > 0);
    return NULL;
}

int main(int argc, char **argv) {
    assert(argc == 2);
    for (int j = 0; j < 4; j++) {
        void *h = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
        if (!h) { fprintf(stderr, "%s\n", dlerror()); return 1; }
        first = (int64_t (*)(void))dlsym(h, "initialized");
        assert(first);
        pthread_t threads[8];
        for (int i = 0; i < 8; i++) assert(!pthread_create(&threads[i], NULL, run, NULL));
        for (int i = 0; i < 8; i++) assert(!pthread_join(threads[i], NULL));
        assert(first() == 9);
        assert(!dlclose(h));
    }
    puts("C reload passed");
}
