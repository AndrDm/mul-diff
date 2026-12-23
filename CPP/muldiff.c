// Cost of x * 0.5f when x is normal (1e-20f) or subnormal (1e-40f).
// Usage: muldiff.exe [logical CPU]     default: CPU 2 (P core), then CPU 8 (E core)
//
// Each test multiplies 1024 floats from one L1-resident array into another and
// times that with QueryPerformanceCounter. The result is throughput: average ns per
// multiply, including its load and store. It is not the latency of one instruction.
#include <windows.h>
#include <intrin.h>
#include <stdio.h>
#include <stdlib.h>

#define COUNT  1024
#define PASSES 1000   // passes over the array in one timed block
// Timed blocks repeat for 0.5 s, so the clock settles; the fastest is reported.

#define FTZ 0x8000    // MXCSR: flush subnormal results to zero
#define DAZ 0x0040    // MXCSR: treat subnormal inputs as zero

static __declspec(align(64)) float in[COUNT];
static __declspec(align(64)) float out[COUNT];

typedef void Kernel(const float *src, float *dst);

// volatile keeps the compiler from vectorising: one MULSS per element.
static __declspec(noinline) void scalar(const float *src, float *dst)
{
    const volatile float *s = src;
    volatile float *d = dst;
    for (int i = 0; i < COUNT; i++) d[i] = s[i] * 0.5f;
}

// One VMULPS per 8 elements.
static __declspec(noinline) void vector(const float *src, float *dst)
{
    const __m256 half = _mm256_set1_ps(0.5f);
    for (int i = 0; i < COUNT; i += 8)
        _mm256_store_ps(dst + i, _mm256_mul_ps(_mm256_load_ps(src + i), half));
}

static double measure(Kernel *kernel, float value, unsigned mxcsrBits)
{
    LARGE_INTEGER freq, start, t0, t1;
    LONGLONG best = MAXLONGLONG;
    unsigned saved = _mm_getcsr();

    QueryPerformanceFrequency(&freq);
    for (int i = 0; i < COUNT; i++) in[i] = value;

    _mm_setcsr(saved | mxcsrBits);
    QueryPerformanceCounter(&start);
    do {
        QueryPerformanceCounter(&t0);
        for (int p = 0; p < PASSES; p++) kernel(in, out);
        QueryPerformanceCounter(&t1);
        if (t1.QuadPart - t0.QuadPart < best) best = t1.QuadPart - t0.QuadPart;
    } while (t1.QuadPart - start.QuadPart < freq.QuadPart / 2);
    _mm_setcsr(saved);
    return best * 1e9 / freq.QuadPart / ((double)PASSES * COUNT);
}

static int run(int cpu)
{
    static const struct { const char *name; float value; unsigned mxcsr; } tests[] = {
        { "1e-20 normal",            1e-20f, 0 },
        { "1e-40 subnormal",         1e-40f, 0 },
        { "1e-40 subnormal FTZ",     1e-40f, FTZ },
        { "1e-40 subnormal FTZ+DAZ", 1e-40f, FTZ | DAZ },
    };
    double scalarBase = 0, vectorBase = 0;
    int id[4];

    if (cpu < 0 || cpu > 63 || !SetThreadAffinityMask(GetCurrentThread(), 1ULL << cpu)) {
        fprintf(stderr, "Cannot run on CPU %d\n", cpu);
        return 1;
    }
    __cpuidex(id, 0x1A, 0);   // EAX[31:24]: 0x40 = Core (P), 0x20 = Atom (E)
    unsigned type = (unsigned)id[0] >> 24;
    printf("\nC, CPU %lu, %s\n", GetCurrentProcessorNumber(),
           type == 0x40 ? "P core" : type == 0x20 ? "E core" : "unknown core type");
    printf("%-25s%12s%8s%12s%8s  %s\n", "", "scalar ns", "ratio", "AVX ns", "ratio", "result bits");

    for (int i = 0; i < 4; i++) {
        double s = measure(scalar, tests[i].value, tests[i].mxcsr);
        double v = measure(vector, tests[i].value, tests[i].mxcsr);
        if (i == 0) { scalarBase = s; vectorBase = v; }
        printf("%-25s%12.3f%7.1fx%12.3f%7.1fx  %08X\n", tests[i].name,
               s, s / scalarBase, v, v / vectorBase, *(unsigned *)out);
    }
    return 0;
}

int main(int argc, char **argv)
{
    SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_HIGHEST);
    if (argc > 1) return run(atoi(argv[1]));
    int failed = run(2);
    return run(8) || failed;
}