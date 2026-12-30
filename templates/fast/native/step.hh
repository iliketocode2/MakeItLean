// `step` in the design: the lowest reading so far, and the largest rise so far, after one more reading.
#pragma once
#include <cstdint>

static inline void step(uint32_t &lowest, uint32_t &best, uint32_t r) {
  if (r < lowest) lowest = r;
  else if (r - lowest > best) best = r - lowest;
}
