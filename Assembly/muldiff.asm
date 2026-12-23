; Cost of x * 0.5 when x is normal (1e-20) or subnormal (1e-40).
; Build:  euroasm muldiff.asm
; Usage:  muldiff.exe [logical CPU]     default: CPU 2 (P core), then CPU 8 (E core)
;
; Each test multiplies 1024 floats from one L1-resident array into another and
; times that with QueryPerformanceCounter. The result is throughput: average ns per
; multiply, including its load and store. It is not the latency of one instruction.

        EUROASM AutoSegment=Yes, Unicode=No, CPU=X64, SIMD=AVX2, AMD=Yes
muldiff PROGRAM Format=PE, Width=64, Model=Flat, Subsystem=CON, IconFile=, Entry=Start:
        INCLUDE winabi.htm, cpuext64.htm

COUNT   EQU 1024                ; floats per array
PASSES  EQU 1000                ; passes over the array in one timed block
                                ; Timed blocks repeat for 0.5 s, so the clock
                                ; settles; the fastest is reported.
FTZ     EQU 0x8000              ; MXCSR: flush subnormal results to zero
DAZ     EQU 0x0040              ; MXCSR: treat subnormal inputs as zero
MXCSR0  EQU 0x1F80              ; MXCSR default: all exceptions masked

[.data]
Half    DD 0x3F000000           ; 0.5
; Tests: input bits, MXCSR, name
Tests   DD 0x1E3CE508, MXCSR0
        DB "1e-20 normal           ",0
        DD 0x000116C2, MXCSR0
        DB "1e-40 subnormal        ",0
        DD 0x000116C2, MXCSR0+FTZ
        DB "1e-40 subnormal FTZ    ",0
        DD 0x000116C2, MXCSR0+FTZ+DAZ
        DB "1e-40 subnormal FTZ+DAZ",0
TestsEnd:
TESTSIZE EQU 32
Head1   DB 13,10,"Assembly, CPU ",0
HeadP   DB ", P core",13,10,0
HeadE   DB ", E core",13,10,0
HeadU   DB ", unknown core type",13,10,0
Head2   DB "                            scalar ns   ratio      AVX ns   ratio  result bits",13,10,0
BadCpu  DB "Cannot run on that CPU",13,10,0
Times   DB "x",0
Crlf    DB 13,10,0
Number  DB 16*B                 ; formatted number, right aligned, zero terminated

[.bss]
Freq    DQ Q
Begin   DQ Q
T0      DQ Q
T1      DQ Q
Base    DQ 2*Q                  ; ticks of the normal case: scalar, AVX
Mxcsr   DD D
Buffers DB (2*4*COUNT+64)*B     ; input and output array, aligned at run time

[.text]
; One MULSS per element. RSI = input, RDI = output.
Scalar  PROC
        MOVSS XMM1,[Half]
        XOR ECX,ECX
.Next:  MOVSS XMM0,[RSI+4*RCX]
        MULSS XMM0,XMM1
        MOVSS [RDI+4*RCX],XMM0
        INC ECX
        CMP ECX,COUNT
        JB .Next:
        RET
        ENDP Scalar

; One VMULPS per 8 elements. RSI = input, RDI = output.
Vector  PROC
        VBROADCASTSS YMM1,[Half]
        XOR ECX,ECX
.Next:  VMULPS YMM0,YMM1,[RSI+4*RCX]
        VMOVAPS [RDI+4*RCX],YMM0
        ADD ECX,8
        CMP ECX,COUNT
        JB .Next:
        VZEROUPPER
        RET
        ENDP Vector

; RBX = kernel, R12 = test. Returns the fastest block in RAX, in counter ticks.
Measure PROC
        LEA RSI,[Buffers+63]
        AND RSI,-64
        LEA RDI,[RSI+4*COUNT]
        MOV EAX,[R12]
        MOV ECX,COUNT
        PUSH RDI
        MOV RDI,RSI
        REP STOSD
        POP RDI
        MOV R14,-1              ; fastest so far
        WinABI QueryPerformanceCounter,Begin
        MOV R13,[Freq]
        SHR R13,1               ; 0.5 s in ticks
.Block: WinABI QueryPerformanceCounter,T0
        LDMXCSR [R12+4]
        MOV R15D,PASSES
.Pass:  CALL RBX
        DEC R15D
        JNZ .Pass:
        MOV EAX,MXCSR0
        MOV [Mxcsr],EAX
        LDMXCSR [Mxcsr]
        WinABI QueryPerformanceCounter,T1
        MOV RAX,[T1]
        SUB RAX,[T0]
        CMP RAX,R14
        JAE .Slower:
        MOV R14,RAX
.Slower:MOV RAX,[T1]
        SUB RAX,[Begin]
        CMP RAX,R13
        JB .Block:
        MOV RAX,R14
        RET
        ENDP Measure

; Print RAX as a decimal with R8 digits after the point, right aligned to R9 characters.
Print   PROC
        PUSH RBX
        PUSH RDI
        LEA RDI,[Number]
        MOV RCX,R9
        ADD RDI,RCX
        MOVB [RDI],0
        MOV EBX,10
.Digit: XOR EDX,EDX
        DIV RBX
        ADD DL,'0'
        DEC RDI
        MOV [RDI],DL
        DEC RCX
        DEC R8
        JNZ .NoPoint:
        DEC RDI
        MOVB [RDI],'.'
        DEC RCX
        JMP .Digit:             ; always a digit before the point
.NoPoint:
        JNS .Digit:             ; still inside the fraction
        TEST RAX,RAX
        JNZ .Digit:
.Pad:   JRCXZ .Show:
        DEC RDI
        MOVB [RDI],' '
        DEC RCX
        JMP .Pad:
.Show:  StdOutput Number
        POP RDI
        POP RBX
        RET
        ENDP Print

; Measure kernel RBX on test R12 and print ns and ratio. RBP = address of its base ticks.
Report  PROC
        CALL Measure
        MOV R14,RAX
        CMPQ [RBP],0
        JNE .HaveBase:
        MOV [RBP],RAX
.HaveBase:
        ; picoseconds = ticks * 1e12 / (frequency * multiplies)
        MOV RCX,[Freq]
        IMUL RCX,RCX,COUNT*PASSES
        MOV RAX,1_000_000_000_000
        MUL R14
        DIV RCX
        MOV R8D,3
        MOV R9D,12
        CALL Print
        MOV RAX,R14             ; ratio in tenths, rounded
        IMUL RAX,RAX,10
        MOV RCX,[RBP]
        MOV RDX,RCX
        SHR RDX,1
        ADD RAX,RDX
        XOR EDX,EDX
        DIV RCX
        MOV R8D,1
        MOV R9D,7
        CALL Print
        StdOutput Times
        RET
        ENDP Report

; Pin to logical CPU RAX and run all tests.
RunCpu  PROC
        CMP RAX,63
        JA .Bad:
        MOV ECX,EAX
        MOV EBX,1
        SHL RBX,CL
        WinABI GetCurrentThread
        WinABI SetThreadAffinityMask,RAX,RBX
        TEST RAX,RAX
        JZ .Bad:
        StdOutput Head1
        WinABI GetCurrentProcessorNumber
        MOV EAX,EAX
        XOR R8D,R8D
        MOV R9D,2
        CALL Print
        MOV EAX,0x1A            ; CPUID leaf 1Ah, EAX[31:24]: 0x40 = Core, 0x20 = Atom
        XOR ECX,ECX
        CPUID
        SHR EAX,24
        CMP EAX,0x40
        JE .P:
        CMP EAX,0x20
        JE .E:
        StdOutput HeadU
        JMP .Tests:
.P:     StdOutput HeadP
        JMP .Tests:
.E:     StdOutput HeadE
.Tests: StdOutput Head2
        XOR EAX,EAX
        MOV [Base],RAX
        MOV [Base+8],RAX
        LEA R12,[Tests]
.Test:  LEA RAX,[R12+8]
        StdOutput RAX
        StdOutput Pad
        LEA RBX,[Scalar]
        LEA RBP,[Base]
        CALL Report
        LEA RBX,[Vector]
        LEA RBP,[Base+8]
        CALL Report
        LEA RAX,[Buffers+63]    ; first result, as left by the AVX kernel
        AND RAX,-64
        MOV EAX,[RAX+4*COUNT]
        LEA RDI,[Number]
        StoH RDI,Size=8
        MOVB [Number+8],0
        StdOutput Pad
        StdOutput Number
        StdOutput Crlf
        ADD R12,TESTSIZE
        LEA RAX,[TestsEnd]
        CMP R12,RAX
        JB .Test:
        RET
.Bad:   StdOutput BadCpu
        WinABI ExitProcess,1
        ENDP RunCpu

Start:  WinABI QueryPerformanceFrequency,Freq
        WinABI GetCurrentThread
        WinABI SetThreadPriority,RAX,2      ; THREAD_PRIORITY_HIGHEST
        GetArg 1
        JC .Both:
        LodD RSI,Size=RCX                   ; decimal text to RAX
        JC .Bad:
        CALL RunCpu
        TerminateProgram 0
.Both:  MOV EAX,2
        CALL RunCpu
        MOV EAX,8
        CALL RunCpu
        TerminateProgram 0
.Bad:   StdOutput BadCpu
        TerminateProgram 1

[.data]
Pad     DB "  ",0
        ENDPROGRAM muldiff