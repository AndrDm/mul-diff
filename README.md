# Subnormal multiplication benchmark

Is multiplying a very small `float` slower than multiplying an ordinary one? Three small programs, in C, Rust and EuroAssembler, time the same multiplication for two values:

```c
float a = 1e-20f;   // normal
float b = 1e-40f;   // subnormal
out = a * 0.5f;     // fast
out = b * 0.5f;     // same instruction, much slower
```

On an Intel Core i7-1355U the subnormal case is roughly 80 to 340 times slower, on P cores and on E cores.

The idea comes from [a LinkedIn post by Amadeus Ferro](https://lnkd.in/p/e6KJHcWN), who measured 0.164 ns against 6.52 ns on a Core Ultra 9 275HX. The post is quoted in [AGENTS.md](AGENTS.md).

## Layout

| Path | Content |
|---|---|
| `CPP/muldiff.c`, `CPP/muldiff.vcxproj` | C version, Visual Studio 2026 project |
| `Rust/src/main.rs`, `Rust/Cargo.toml` | Rust version, no external crates |
| `Assembly/muldiff.asm`, `Assembly/euroasm.ini` | EuroAssembler version and its local options |

## Requirements

- Windows 11 x64 and a CPU with AVX2
- C: Visual Studio 2026 with the C++ workload (toolset v145)
- Rust: a stable MSVC toolchain (built with 1.100.1)
- Assembly: [EuroAssembler](https://euroassembler.eu) (built with version 20261031)

## Build

C, from a Developer PowerShell in `CPP`, or open the project in Visual Studio and build Release x64:

```powershell
msbuild muldiff.vcxproj /p:Configuration=Release /p:Platform=x64
```

Rust, in `Rust`:

```powershell
cargo build --release
```

Assembly, in `Assembly`. `euroasm.ini` contains the absolute path of the EuroAssembler `maclib` folder, so adjust it to your installation first:

```powershell
euroasm muldiff.asm
```

The programs are then `CPP\x64\Release\muldiff.exe`, `Rust\target\release\muldiff.exe` and `Assembly\muldiff.exe`.

## Run

```powershell
.\muldiff.exe
```

Without an argument the program tests logical CPU 2 and then CPU 8. On the i7-1355U, CPUs 0 to 3 belong to P cores and 4 to 11 are E cores. Pass a number to test another CPU:

```powershell
.\muldiff.exe 9
```

Each program pins itself to that CPU and prints the core type it reads from CPUID. A run takes about 4 seconds per CPU. For steady numbers, close other programs, plug in the power supply and repeat the run.

Example output:

```
Assembly, CPU  8, E core
                            scalar ns   ratio      AVX ns   ratio  result bits
1e-20 normal                    0.548    1.0x       0.073    1.0x  1DBCE508
1e-40 subnormal                79.858  145.6x      22.607  306.2x  00008B61
1e-40 subnormal FTZ            80.280  146.3x      22.670  307.1x  00000000
1e-40 subnormal FTZ+DAZ         0.548    1.0x       0.073    1.0x  00000000
```

- **scalar**: one multiply instruction per float (`MULSS` or `VMULSS`).
- **AVX**: one `VMULPS` per 8 floats. The time is still per float.
- **ratio**: time relative to the normal case in the same column.
- **result bits**: the first product as a raw 32-bit pattern. `00000000` means the result was flushed to zero.
- **FTZ, DAZ**: two bits in the MXCSR control register, explained below.

## What is measured

Each test multiplies 1024 floats from one array into another. Both arrays fit in the L1 cache. A timed block is 1000 passes over the array, measured with `QueryPerformanceCounter`. Blocks repeat for 0.5 s so the clock speed settles, and the fastest block is reported.

The result is **throughput**: average time per multiply, including its load, its store and the loop. It is not the latency of a single instruction. That is why the normal case can take less than one clock cycle per float.

## Results on the i7-1355U

Median of three runs on 2026-12-23, in ns per float:

| Program | Core | scalar, normal | scalar, subnormal | AVX, normal | AVX, subnormal |
|---|---|---|---|---|---|
| C | P | 0.243 | 29.6 | 0.027 | 3.75 |
| Rust | P | 0.242 | 40.6 | 0.031 | 4.27 |
| Assembly | P | 0.209 | 27.3 | 0.046 | 3.59 |
| C | E | 0.501 | 80.5 | 0.067 | 22.5 |
| Rust | E | 0.307 | 80.7 | 0.076 | 22.5 |
| Assembly | E | 0.548 | 80.6 | 0.073 | 22.8 |

The normal-case times vary between runs, and between programs because the compilers unroll the loops differently. Treat the ratios as approximate.

## Why the same instruction gets slower

### Fixed timings assume ordinary inputs

Instruction tables list one latency and one throughput for `MULSS`, `VMULSS` or `VMULPS`. Those figures hold for the fast path, which normal numbers take. They are not a guarantee for every input value.

### The instructions are identical

This is the scalar loop of the Assembly version. Both values run through it; only the data in memory differs:

```asm
.Next:  MOVSS XMM0,[RSI+4*RCX]   ; 1e-20f or 1e-40f
        MULSS XMM0,XMM1          ; * 0.5f
        MOVSS [RDI+4*RCX],XMM0
        INC ECX
        CMP ECX,COUNT
        JB .Next:
```

The C compiler produces the same loop with `VMULSS`, and Rust the same with `MULSS`, unrolled four times.

### What is different about 1e-40f

A normal `float` has an implicit leading 1 in front of its 23 stored mantissa bits. Below about 1.18e-38 the exponent field is already 0 and cannot go lower, so the implicit 1 disappears and the mantissa starts with zeros. Such a number is subnormal (also called denormal).

| Value | Bits | Exponent field | Kind |
|---|---|---|---|
| 1e-20f | `1E3CE508` | 60 | normal |
| 1e-40f | `000116C2` | 0 | subnormal |

### What the CPU does with it

- **Normal input:** the pipelined multiplier handles it directly, and a new multiplication can start every cycle.
- **Subnormal input:** on this CPU the fast path apparently cannot finish the operation. The core switches to a microcode routine that computes the exact result, then continues. This is called a **microcode assist**. It interrupts the pipelined flow, so throughput collapses as well as latency.

Intel's oneMKL guide says that operations on denormals are slower because they are usually [handled through an assist instead of directly in hardware](https://www.intel.com/content/www/us/en/docs/onemkl/developer-guide-windows/2026-0/operating-on-denormals.html).

### How the measurements fit

- **P core:** one `MULSS` takes about 27 to 41 ns, and one `VMULPS` about 29 to 34 ns for all 8 floats. The cost is per instruction, not per float.
- **E core:** one `MULSS` takes about 81 ns, and one `VMULPS` about 180 ns, roughly double. That fits an E core that processes a 256-bit operation as two 128-bit halves.
- **FTZ and DAZ together:** the penalty disappears although the instructions stay the same.

**This is an inference.** The programs measure time only. They do not count assists, so the microcode assist is concluded from the timings and Intel's documentation. To prove it, count the events Intel lists for these cores: `ASSISTS.FP` on the [P core](https://github.com/intel/perfmon/blob/main/ADL/events/alderlake_goldencove_core.json) and `MACHINE_CLEARS.FP_ASSIST` on the [E core](https://github.com/intel/perfmon/blob/main/ADL/events/alderlake_gracemont_core.json). On Windows that needs a tool such as Intel VTune.

## Avoiding the penalty

Two MXCSR bits trade exactness for speed:

- **FTZ** (flush to zero) replaces subnormal *results* with 0.
- **DAZ** (denormals are zero) treats subnormal *inputs* as 0.

FTZ alone does not help in this test, because the input is already subnormal. With FTZ and DAZ together the penalty is gone, but `1e-40f * 0.5f` is then 0. In C:

```c
_MM_SET_FLUSH_ZERO_MODE(_MM_FLUSH_ZERO_ON);
_MM_SET_DENORMALS_ZERO_MODE(_MM_DENORMALS_ZERO_ON);
```

The setting applies to the current thread and is not IEEE 754 compliant, so use it only where tiny values may become 0.

## Differences from the original post

- The post reports no penalty on its E cores (Skymont). The E cores of the i7-1355U have a larger penalty than its P cores.
- The post recommends FTZ. For inputs that are already subnormal, this CPU needs DAZ as well.

The post used a newer CPU generation, so both results can be right.

## Licence

[CC0 1.0](LICENSE)