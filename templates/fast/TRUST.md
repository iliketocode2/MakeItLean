# AppName: Trust manifest

> TEMPLATE: rewrite every row for your program. `mil audit` checks that every name cited here exists.

What each requirement rests on. The design is proven in Lean. The C++ is tested against the rule, and speed is measured.

| Req | Requirement | Status | Evidence |
|---|---|---|---|
| R1, R2 | The design gives the answer of the rule | Proven for the design | `impl_largestRise_ok` (filled by `AppNameImpl.largestRise_ok`) |
| R1, R2 | The rule says what we mean: nothing rises further, and the answer occurs | Proven about the rule | `largestRise_le`, `largestRise_occurs` |
| R1, R2 | The C++ function gives the same answers | Tested | `mil native`: `largest_rise` against `AppName.Spec.largestRise`, random series, memory checks, planted bugs; up to a million readings against the proven design |
| R1, R2 | The C++ follows the design | Tested | `mil native`: `rise_step` against `AppNameImpl.step`, and `largest_rise` uses `step.hh` |
| R3 | Reading lines, printing answers, refusing other input | Tested | `goal/workload.py` compares every answer with `AppName.Spec.largestRise` tries a very long line and 18 kinds of input that must be refused, and runs once with memory checks |
| R4 | Processor time and memory | Measured | `mil bench`; history in `IMPROVEMENTS.md` |

## Trusted, not verified
1. **The rule and the goal:** that they say what you want, and that the workload stands for real use (your sign-off).
2. **`native/main.cc`:** only the workload tries it: no bugs are planted in it. The workload does not try input that cannot be read or output that cannot be
   written.
3. **The Lean kernel, the C++ compiler and library, and Linux.**

## What the tests do not show
A wrong answer that needs an input nobody tried. The C++ is tested against the design, not proven to follow it.
