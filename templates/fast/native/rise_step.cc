// `step` in the form that `mil native` can call. The program does not need this file.
#include "mil_native.h"
#include "step.hh"

size_t rise_step(uint32_t lowest, uint32_t best, uint32_t r, uint32_t *seen, size_t) {
  step(lowest, best, r);
  seen[0] = lowest;
  seen[1] = best;
  return 2;
}
