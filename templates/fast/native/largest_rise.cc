// The design in impl/AppNameImpl/Core.lean, in C++: one pass that remembers the lowest reading so far.
#include "mil_native.h"
#include "step.hh"

uint32_t largest_rise(const uint32_t *readings, size_t n) {
  if (n == 0) return 0;
  uint32_t lowest = readings[0], best = 0;
  for (size_t i = 1; i < n; i++) step(lowest, best, readings[i]);
  return best;
}
