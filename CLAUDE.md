@AGENTS.md

# Working in this repository

AGENTS.md is the task description. README.md has the results and the explanation. This file covers what you need to change the code.

## Build and run

Run each block from the repository root, in PowerShell. `msbuild`, `cargo` and `euroasm` may not be on PATH:

- MSBuild: `C:\Program Files\Microsoft Visual Studio\18\Professional\MSBuild\Current\Bin\MSBuild.exe`
- Cargo: `%USERPROFILE%\.cargo\bin\cargo.exe`
- EuroAssembler: `%USERPROFILE%\Downloads\euroasm\euroasm.exe`

```powershell
msbuild CPP\muldiff.vcxproj /p:Configuration=Release /p:Platform=x64
cargo build --release --manifest-path Rust\Cargo.toml
Push-Location Assembly; euroasm muldiff.asm; Pop-Location   # must run in Assembly, to find euroasm.ini
```

```powershell
CPP\x64\Release\muldiff.exe        # CPU 2 (P core), then CPU 8 (E core)
Rust\target\release\muldiff.exe 9  # one logical CPU
Assembly\muldiff.exe
```

There are no automated tests. After a change, run all three programs and check that:

- the result bits are `1DBCE508`, `00008B61`, `00000000`, `00000000`, in that order
- the core type printed matches the CPU
- an invalid CPU number such as 99 gives an error message and exit code 1

## Keep the three programs equivalent

They share the same tests, constants (1024 floats, 1000 passes per block, 0.5 s per test), output columns and command line. Change all three together, and update README.md when output or results change.

## Rules for the benchmark code

- The scalar kernel must stay one multiply per float. C and Rust use volatile access to stop the compiler from vectorising it. After changing a kernel, check the generated code: MSVC writes a listing to `CPP\muldiff\x64\Release\muldiff.asm`.
- Change MXCSR only around the kernel calls and restore it afterwards.
- Keep the 0.5 s per test. Shorter runs gave unstable normal-case times because the clock had not settled.
- Do not run the programs in parallel with each other or with a build.

## EuroAssembler notes

- `euroasm.ini` holds absolute paths to the EuroAssembler `maclib` and `objlib` folders.
- Inside a called procedure, end the program with `WinABI ExitProcess,1`. `TerminateProgram` crashed there.
- A build is clean when it ends with errorlevel 0.

## Claims

- Report what was measured on this machine, even where it disagrees with the LinkedIn post.
- The numbers are throughput, not latency.
- The microcode assist is inferred from timings and Intel's documentation, not counted. Keep saying so unless someone measures `ASSISTS.FP` or `MACHINE_CLEARS.FP_ASSIST`.