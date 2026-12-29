# Compiler regression probes

Run `make audit-probes` from a Linux x86-64 checkout. It builds the current
native compiler and runs [the probes](../../tools/audit-probes.y) in temporary
projects. Select individual checks with `make audit-probes PROBES="cache stack"`.
To run against an already built `./ynew`:

```sh
./ynew run tools/audit-probes.y -- --probe lifetime --probe optimize
```

| Probe | What must hold |
|---|---|
| `lifetime` | Under `--gc=never`, an owned generic loop passes. A specialization whose allocation escapes is rejected with Y103 regardless of call order. |
| `cache` | Editing a consumed default argument in a source std unit invalidates cached project code. Warm and clean builds print the same new value. |
| `stack` | Large call chains and local-variable lists check successfully on an 8 MiB stack. Timings are observations, not thresholds. |
| `optimize` | Push/pop folding must retain a register definition used by an intervening instruction, in both speed and size modes. |
| `target-size` | For each program in `bench/y`, size mode does not grow the output on x86-64, AArch64 or WebAssembly. |
| `bootstrap` | Git tracks both files required for the C seed. `make bootstrap-check` separately verifies their contents. |

`make semantic-oracle` checks generated programs against a separate arithmetic
and evaluation-order model across native/web, speed/size and packed/source std.
To replay a different seed, use `./ynew run tools/semantic-oracle.y -- ./ynew --seed 42`.

Use [the pass map](README.md) to locate the responsible phase and
[the test guide](../../test/SUITES.md) to select the corresponding suite.
For a clean bootstrap and release gate, see [PORTING.md](../../PORTING.md).
