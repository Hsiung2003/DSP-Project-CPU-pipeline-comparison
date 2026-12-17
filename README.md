# DSP-Project-CPU-pipeline-comparison
In this project, we compare two version of CPU's. One with pipeline architecture and another without pipeline architecture.

Both CPUs support the same 10 RV32I instructions so they can be compared on the same benchmark:
`add, sub, and, or, slt, lw, sw, beq, jal, jalr`

## Layout

```
final_pipeline/01_RTL/   5-stage pipelined core (trimmed to the 10 instructions) + I/D cache
benchmark/               shared benchmark for HW2 (non-pipeline) and Final (pipeline)
  gen_bench.py           assembler + reference ISA model, generates all pattern files
  final/00_TESTBED/      pattern + testbench for the Final project environment
  hw2/00_TESTBED/        pattern + testbench for the HW2 environment
  README.md              how to run (in Chinese)
```

See [benchmark/README.md](benchmark/README.md) for how to run the simulations and compare cycle counts.
