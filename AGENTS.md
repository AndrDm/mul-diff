# CPU Multipliction Check

Amadeus Ferro on LinkedIn noticed that multiplication time depends on value.

> float a = 1e-20f;
> float b = 1e-40f;
>
> Multiplying a by 0.5 costs 0.164 ns. Multiplying b costs 6.52.

https://lnkd.in/p/e6KJHcWN

Original Post:

```
I ran the same multiply twice and the second one took 39 times longer. Same binary, same instruction. The only thing that changed was the number.

float a = 1e-20f;
float b = 1e-40f;

Multiplying a by 0.5 costs 0.164 ns. Multiplying b costs 6.52.

A float carries an implicit leading 1 in front of its mantissa. That's what normalised means, and it's a free bit of precision. The trick holds as long as the exponent field has room to shift. Once the exponent hits zero there is nothing left to borrow, so the implicit 1 goes away and the mantissa starts filling with leading zeros instead. You keep getting closer to zero and lose a bit of precision at every step. Those are subnormals, below 1.17e-38.

They're rare, so they don't get the fast path. On the Lion Cove P-core each one takes a microcode assist. On the Skymont E-core they cost nothing at all, 0.13 ns either way, at a lower clock.

It isn't an exotic case. PyTorch ships torch.set_flush_denormal(True) for exactly this, and the classic report is a conv layer running slower on trained weights than on random ones, because training pushed a chunk of them down past the boundary. Anything that decays toward zero gets there eventually: weight decay, exponential smoothing, a damped integrator in a control loop.

In C it's the same switch one level down: _MM_SET_FLUSH_ZERO_MODE(_MM_FLUSH_ZERO_ON). The E-core never needed it.
```

Also Gig image provided

![](C:\Users\Andrey\Desktop\mul-diff\1797848018423.gif)

## Proof

The goal is to proof this with C, Rust and Assembly

* Windows 11
* VisualStudio 2026
* EuroAssembelr

This test shall be run on E cores or P Cores. I have i7-1355U where cores 0...3 are Performance, an 4...11 - Efficiency.

## Project

There are three folders: CPP, Rust and Assembly. Need three simple projects to check. Use performance counters to check.