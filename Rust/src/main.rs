// Cost of x * 0.5 when x is normal (1e-20) or subnormal (1e-40).
// Usage: muldiff.exe [logical CPU]     default: CPU 2 (P core), then CPU 8 (E core)
//
// Each test multiplies 1024 floats from one L1-resident array into another and
// times that with QueryPerformanceCounter. The result is throughput: average ns per
// multiply, including its load and store. It is not the latency of one instruction.
use std::arch::{asm, x86_64::*};
use std::ffi::c_void;
use std::hint::black_box;

const COUNT: usize = 1024;
const PASSES: usize = 1000; // passes over the array in one timed block
// Timed blocks repeat for 0.5 s, so the clock settles; the fastest is reported.

const FTZ: u32 = 0x8000; // MXCSR: flush subnormal results to zero
const DAZ: u32 = 0x0040; // MXCSR: treat subnormal inputs as zero

#[link(name = "kernel32")]
extern "system" {
    fn QueryPerformanceCounter(count: *mut i64) -> i32;
    fn QueryPerformanceFrequency(freq: *mut i64) -> i32;
    fn GetCurrentThread() -> *mut c_void;
    fn GetCurrentProcessorNumber() -> u32;
    fn SetThreadAffinityMask(thread: *mut c_void, mask: usize) -> usize;
    fn SetThreadPriority(thread: *mut c_void, priority: i32) -> i32;
}

#[repr(align(64))]
struct Buffer([f32; COUNT]);

type Kernel = unsafe fn(*const f32, *mut f32);

// Volatile access keeps the compiler from vectorising: one MULSS per element.
#[inline(never)]
unsafe fn scalar(src: *const f32, dst: *mut f32) {
    for i in 0..COUNT {
        dst.add(i).write_volatile(src.add(i).read_volatile() * 0.5);
    }
}

// One VMULPS per 8 elements.
#[inline(never)]
#[target_feature(enable = "avx")]
unsafe fn vector(src: *const f32, dst: *mut f32) {
    let half = _mm256_set1_ps(0.5);
    for i in (0..COUNT).step_by(8) {
        _mm256_store_ps(dst.add(i), _mm256_mul_ps(_mm256_load_ps(src.add(i)), half));
    }
}

fn counter() -> i64 {
    let mut t = 0;
    unsafe { QueryPerformanceCounter(&mut t) };
    t
}

fn get_mxcsr() -> u32 {
    let mut v = 0u32;
    unsafe { asm!("stmxcsr [{}]", in(reg) &mut v, options(nostack)) };
    v
}

// Rust formally assumes the default MXCSR. Only the kernels run while it is changed.
fn set_mxcsr(v: u32) {
    unsafe { asm!("ldmxcsr [{}]", in(reg) &v, options(nostack)) };
}

/// Returns ns per multiply and the bits of the first result.
fn measure(kernel: Kernel, value: f32, mxcsr_bits: u32) -> (f64, u32) {
    let input = Buffer([value; COUNT]);
    let mut output = Buffer([0.0; COUNT]);
    let mut freq = 0;
    unsafe { QueryPerformanceFrequency(&mut freq) };

    let mut best = i64::MAX;
    let saved = get_mxcsr();
    set_mxcsr(saved | mxcsr_bits);
    let begin = counter();
    while counter() - begin < freq / 2 {
        let start = counter();
        for _ in 0..PASSES {
            unsafe { black_box(kernel)(black_box(input.0.as_ptr()), black_box(output.0.as_mut_ptr())) };
        }
        best = best.min(counter() - start);
    }
    set_mxcsr(saved);

    let ns = best as f64 * 1e9 / freq as f64 / (PASSES * COUNT) as f64;
    (ns, black_box(&output).0[0].to_bits())
}

fn run(cpu: usize) {
    let pinned = cpu < 64 && unsafe { SetThreadAffinityMask(GetCurrentThread(), 1 << cpu) } != 0;
    if !pinned {
        eprintln!("Cannot run on CPU {cpu}");
        std::process::exit(1);
    }
    // CPUID leaf 1Ah, EAX[31:24]: 0x40 = Core (P), 0x20 = Atom (E)
    #[allow(unused_unsafe)]
    let core = match unsafe { __cpuid_count(0x1A, 0) }.eax >> 24 {
        0x40 => "P core",
        0x20 => "E core",
        _ => "unknown core type",
    };
    println!("\nRust, CPU {}, {core}", unsafe { GetCurrentProcessorNumber() });
    println!("{:25}{:>12}{:>8}{:>12}{:>8}  result bits", "", "scalar ns", "ratio", "AVX ns", "ratio");

    let tests = [
        ("1e-20 normal", 1e-20f32, 0),
        ("1e-40 subnormal", 1e-40, 0),
        ("1e-40 subnormal FTZ", 1e-40, FTZ),
        ("1e-40 subnormal FTZ+DAZ", 1e-40, FTZ | DAZ),
    ];
    let mut base = None;
    for (name, value, mxcsr) in tests {
        let (s, _) = measure(scalar, value, mxcsr);
        let (v, bits) = measure(vector, value, mxcsr);
        let (s0, v0) = *base.get_or_insert((s, v));
        println!("{name:25}{s:12.3}{:7.1}x{v:12.3}{:7.1}x  {bits:08X}", s / s0, v / v0);
    }
}

fn main() {
    unsafe { SetThreadPriority(GetCurrentThread(), 2) }; // THREAD_PRIORITY_HIGHEST
    match std::env::args().nth(1) {
        Some(arg) => run(arg.parse().expect("the argument must be a logical CPU number")),
        None => {
            run(2);
            run(8);
        }
    }
}